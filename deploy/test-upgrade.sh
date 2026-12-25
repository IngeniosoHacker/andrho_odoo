#!/usr/bin/env bash
# Before releasing: does an ERP on the release clients run today upgrade
# cleanly to this working tree? Runs on your machine with Docker, nothing
# remote:
#
#   bash deploy/test-upgrade.sh                    # base = origin/main
#   bash deploy/test-upgrade.sh <sha>              # base = the release clients run
#                                                  #   (docker inspect -f '{{index .Config.Labels "andrho.release"}}' odoo-andrho)
#   KEEP=1 bash deploy/test-upgrade.sh             # leave Odoo running on :18069 (admin/admin) to look at it
#   MODULES=stock,andrho_core PORT=18070 bash ...   # another client's modules, another port
#
# 1. Builds the base commit and the working tree as images.
# 2. Creates a database with the base image and the modules a client has
#    (Inventario, ventas, contactos and AndRho's modules), with a product.
# 3. Upgrades it with the new image exactly like upgrade-client.sh (-u of
#    every module in addons/).
# 4. Checks that no module is left half-way, that every AndRho module's
#    version in the database is the one in its manifest, and that the
#    server answers /web/health.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
BASE="${1:-origin/main}"
MODULES="${MODULES:-stock,sale_management,contacts,andrho_core,andrho_live_sale}"
PORT="${PORT:-18069}"
P="andrho-upgrade-test"
cleanup() {
  [[ "${KEEP:-}" == "1" ]] && return
  docker rm -f "$P-odoo" "$P-pg" >/dev/null 2>&1 || true
  docker network rm "$P" >/dev/null 2>&1 || true
  docker volume rm "$P-fs" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup

base_sha="$(git rev-parse --short "$BASE")"
echo "== images: base $base_sha, new = working tree"
git archive "$base_sha" | docker build -q -t "$P:base" - >/dev/null
docker build -q -t "$P:new" . >/dev/null

docker network create "$P" >/dev/null
docker run -d --name "$P-pg" --network "$P" -e POSTGRES_USER=odoo -e POSTGRES_PASSWORD=odoo postgres:16-alpine >/dev/null
until docker exec "$P-pg" pg_isready -U odoo >/dev/null 2>&1; do sleep 1; done
sleep 2
E=(--network "$P" -e HOST="$P-pg" -e USER=odoo -e PASSWORD=odoo -v "$P-fs:/var/lib/odoo")

echo "== install with the base ($MODULES)"
docker run --rm "${E[@]}" "$P:base" odoo -d client -i "$MODULES" --without-demo=all --stop-after-init 2>&1 \
  | grep -E "ERROR|CRITICAL|Traceback" && { echo "base install failed"; exit 1; } || true
docker run --rm -i "${E[@]}" "$P:base" odoo shell -d client --no-http >/dev/null 2>&1 <<'PY'
env["product.product"].create({"name": "Producto de prueba", "list_price": 100, "is_storable": True})
env.ref("base.user_admin").password = "admin"
env.cr.commit()
PY

mods="$(docker run --rm --entrypoint sh "$P:new" -c 'for d in /mnt/extra-addons/*/; do [ -f "$d/__manifest__.py" ] && basename "$d"; done' | paste -sd, -)"
echo "== upgrade with the new image (-u $mods)"
out="$(docker run --rm "${E[@]}" "$P:new" odoo -d client -u "$mods" --stop-after-init 2>&1)"
echo "$out" | grep -E "Running upgrade" || true
if echo "$out" | grep -E "ERROR|CRITICAL|Traceback"; then echo "UPGRADE FAILED"; exit 1; fi

echo "== checks"
echo "  installed now: $(docker exec "$P-pg" psql -U odoo -d client -Atc "select string_agg(name, ',' order by name) from ir_module_module where state='installed' and (name like 'andrho%' or name in ('sale','sale_stock','sale_management','stock'))")"
fail=0
half="$(docker exec "$P-pg" psql -U odoo -d client -Atc "select name||' '||state from ir_module_module where state not in ('installed','uninstalled','uninstallable')")"
[[ -z "$half" ]] || { echo "modules left half-way: $half"; fail=1; }
for m in ${mods//,/ }; do
  want="$(sed -nE 's/.*"version": *"([^"]+)".*/\1/p' "addons/$m/__manifest__.py")"
  got="$(docker exec "$P-pg" psql -U odoo -d client -Atc "select latest_version from ir_module_module where name='$m' and state='installed'")"
  [[ -z "$got" ]] && { echo "  $m: not installed in the test database (skipped)"; continue; }
  if [[ "$got" == "$want" ]]; then echo "  $m: $got ok"; else echo "  $m: database $got, manifest $want"; fail=1; fi
done
docker run -d --name "$P-odoo" "${E[@]}" -p "$PORT":8069 "$P:new" odoo -d client --db-filter=client >/dev/null
for _ in $(seq 1 60); do
  if curl -fs http://127.0.0.1:$PORT/web/health >/dev/null 2>&1; then echo "  server: /web/health ok"; break; fi
  sleep 2
done
curl -fs http://127.0.0.1:$PORT/web/health >/dev/null 2>&1 || { echo "  server doesn't answer"; fail=1; }
[[ "${KEEP:-}" == "1" ]] && echo "Odoo on http://127.0.0.1:$PORT/web/login?local=1 (admin/admin). Clean up: KEEP= bash deploy/test-upgrade.sh is not needed; docker rm -f $P-odoo $P-pg; docker network rm $P; docker volume rm $P-fs"
[[ "$fail" == "0" ]] && echo "== OK: base $base_sha upgrades cleanly" || { echo "== FAILED"; exit 1; }

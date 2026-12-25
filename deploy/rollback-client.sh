#!/usr/bin/env bash
# Puts a client's ERP back to its last backup (taken by upgrade-client.sh
# before each upgrade): restores the database and files and recreates the
# container with the image it ran before. Anything the client did after
# that backup is lost, so use it only when an upgrade broke the ERP.
#
#   bash odoo/rollback-client.sh <client_id>                 # last backup
#   bash odoo/rollback-client.sh <client_id> <backup_dir>    # a given one
set -euo pipefail
VPS_ENV="${ANDRHO_DIR:-/opt/andrho}/vps.env"
if [[ -f "$VPS_ENV" ]]; then set -a; . "$VPS_ENV"; set +a; fi
ANDRHO_DIR="${ANDRHO_DIR:-/opt/andrho}"
PG_IMAGE="${PG_IMAGE:-postgres:16}"
NETWORK="${NETWORK:-andrho}"
BACKUP_DIR="${BACKUP_DIR:-$ANDRHO_DIR/backups}"

id="${1:?client_id required}"
[[ "$id" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || { echo "invalid client_id: $id" >&2; exit 2; }
dir="${2:-$(ls -1d "$BACKUP_DIR/$id"/*/ 2>/dev/null | sort | tail -1)}"
dir="${dir%/}"
db="odoo_${id//-/_}" name="odoo-$id" conf="$ANDRHO_DIR/clients/$id/odoo.conf"
[[ -f "$dir/$db.dump" && -f "$dir/filestore.tgz" ]] || { echo "$id: no backup in '$dir'" >&2; exit 1; }
image="$(cat "$dir/previous-image")"
conf_get() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*(.*)$/\1/p" "$conf" | tail -1; }
# Everything is read and checked before the ERP stops.
pg_host="$(conf_get db_host)" pg_port="$(conf_get db_port)" pg_user="$(conf_get db_user)" pg_pass="$(conf_get db_password)"
[[ -n "$pg_host" && -n "$pg_user" && -n "$pg_pass" ]] || { echo "$id: can't read the database credentials in $conf" >&2; exit 1; }
docker image inspect "$image" >/dev/null 2>&1 || { echo "$id: the previous image $image is no longer here" >&2; exit 1; }

echo "$id: restoring $dir with $image"
labels=()
while IFS= read -r l; do
  [[ -n "$l" ]] && labels+=(--label "$l")
done < <(docker inspect -f '{{range $k, $v := .Config.Labels}}{{printf "%s=%s\n" $k $v}}{{end}}' "$name" \
  | grep -E '^(andrho\.|traefik\.)' | grep -v '^andrho\.release=')
labels+=(--label "andrho.release=$(cat "$dir/previous-release" 2>/dev/null)")

docker stop "$name" >/dev/null
trap 'echo "$id: rollback FAILED half-way; starting the container as it was (check the database)" >&2; docker start "$name" >/dev/null 2>&1' ERR
# pg_restore --clean warns about objects that don't exist yet; only its exit code matters.
docker run --rm --network "$NETWORK" -e PGPASSWORD="$pg_pass" -v "$dir:/in:ro" "$PG_IMAGE" \
  pg_restore -h "$pg_host" -p "${pg_port:-5432}" -U "$pg_user" -d "$db" --clean --if-exists --no-owner --single-transaction /in/"$db".dump
docker run --rm -v "odoo-$id-data:/data" -v "$dir:/in:ro" "$PG_IMAGE" sh -c 'rm -rf /data/* && tar xzf /in/filestore.tgz -C /data'
trap - ERR
docker rm "$name" >/dev/null
docker run -d --name "$name" --restart unless-stopped --network "$NETWORK" "${labels[@]}" \
  -v "odoo-$id-data:/var/lib/odoo" -v "$conf:/etc/odoo/odoo.conf:ro" "$image" odoo -c /etc/odoo/odoo.conf >/dev/null
for _ in $(seq 1 60); do
  if docker exec "$name" curl -fs http://localhost:8069/web/health >/dev/null 2>&1; then echo "$id: back to $dir"; exit 0; fi
  sleep 2
done
echo "$id: restored but /web/health doesn't answer; check docker logs $name" >&2
exit 1

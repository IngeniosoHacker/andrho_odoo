#!/usr/bin/env bash
# Brings an EXISTING client's ERP up to the current andrho-odoo image:
# backs up its database and files, runs Odoo's module upgrade (-u) for
# AndRho's modules and recreates the container from the new image. Never
# creates anything and never touches the client's passwords or SSO secret
# (that's provision-client.sh, which must NOT be run again for an existing
# client).
#
#   bash odoo/upgrade-client.sh <client_id>           # one client
#   bash odoo/upgrade-client.sh --all                 # every odoo-* container
#   bash odoo/upgrade-client.sh --all-except <id>     # every one but <id>
#
# Normally run by release.sh (which builds the image and tries a test
# client first), not by hand. Versioned in andrho_odoo/deploy/; release.sh
# installs it in /opt/andrho/VPS/odoo/.
#
# Why it's needed: `docker restart` keeps the image the container was
# created with, so a rebuilt image only reaches a client when the container
# is recreated. And when the new image changes a module (fields, data,
# migrations), the database must be upgraded before the server starts with
# it, or reading a record fails ("column ... does not exist").
#
# Modules: every module in the image's /mnt/extra-addons (AndRho's own);
# Odoo only upgrades the ones a database has installed. UPGRADE_MODULES
# overrides the list.
#
# Backup: before touching a client, pg_dump of its database and a tar of its
# files go to $BACKUP_DIR/<client_id>/<date>-<release>/ (the last
# $KEEP_BACKUPS are kept). rollback-client.sh puts one back.
#
# DRY_RUN=1 prints what it would do. The ERP is down about a minute per client.
set -euo pipefail
VPS_ENV="${ANDRHO_DIR:-/opt/andrho}/vps.env"
if [[ -f "$VPS_ENV" ]]; then set -a; . "$VPS_ENV"; set +a; fi
ANDRHO_DIR="${ANDRHO_DIR:-/opt/andrho}"
ODOO_IMAGE="${ODOO_IMAGE:-andrho-odoo:19.0}"
PG_IMAGE="${PG_IMAGE:-postgres:16}"
NETWORK="${NETWORK:-andrho}"
BACKUP_DIR="${BACKUP_DIR:-$ANDRHO_DIR/backups}"
KEEP_BACKUPS="${KEEP_BACKUPS:-5}"
RELEASE="${RELEASE:-$(docker image inspect -f '{{index .Config.Labels "andrho.release"}}' "$ODOO_IMAGE" 2>/dev/null || true)}"
RELEASE="${RELEASE:-unknown}"

run() {
  if [[ "${DRY_RUN:-}" == "1" ]]; then echo "dry run: $*"; else "$@"; fi
}

modules() {
  if [[ -n "${UPGRADE_MODULES:-}" ]]; then echo "$UPGRADE_MODULES"; return; fi
  docker run --rm --entrypoint sh "$ODOO_IMAGE" -c \
    'for d in /mnt/extra-addons/*/; do [ -f "$d/__manifest__.py" ] && basename "$d"; done' | paste -sd, -
}

conf_get() { # conf_get <odoo.conf> <key>
  sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*(.*)$/\1/p" "$1" | tail -1
}

backup_one() { # backup_one <id> <db> <conf>: database (pg_dump -Fc) + files
  local id="$1" db="$2" conf="$3"
  local dir="$BACKUP_DIR/$id/$(date -u +%Y%m%dT%H%M%SZ)-$RELEASE"
  if [[ "${DRY_RUN:-}" == "1" ]]; then echo "dry run: backup $db and odoo-$id-data to $dir"; return; fi
  mkdir -p "$dir" && chmod 700 "$BACKUP_DIR" "$BACKUP_DIR/$id" "$dir"
  docker run --rm --network "$NETWORK" -e PGPASSWORD="$(conf_get "$conf" db_password)" "$PG_IMAGE" \
    pg_dump -h "$(conf_get "$conf" db_host)" -p "$(conf_get "$conf" db_port)" -U "$(conf_get "$conf" db_user)" -Fc "$db" \
    > "$dir/$db.dump"
  docker run --rm -v "odoo-$id-data:/data:ro" -v "$dir:/out" "$PG_IMAGE" tar czf /out/filestore.tgz -C /data .
  docker inspect -f '{{.Config.Image}}' "odoo-$id" > "$dir/previous-image"
  docker inspect -f '{{index .Config.Labels "andrho.release"}}' "odoo-$id" > "$dir/previous-release" || true
  echo "$id: backup in $dir ($(du -sh "$dir" | cut -f1))"
  # Keep the last $KEEP_BACKUPS.
  ls -1d "$BACKUP_DIR/$id"/*/ 2>/dev/null | sort \
    | awk -v keep="$KEEP_BACKUPS" '{ d[NR] = $0 } END { for (i = 1; i <= NR - keep; i++) print d[i] }' \
    | while IFS= read -r old; do rm -rf "$old"; done
}

upgrade_one() {
  local id="$1" name="odoo-$1"
  if ! [[ "$id" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]; then
    echo "invalid client_id: $id" >&2
    return 2
  fi
  local conf="$ANDRHO_DIR/clients/$id/odoo.conf"
  if ! docker inspect "$name" >/dev/null 2>&1 || [[ ! -f "$conf" ]]; then
    echo "$id: no container $name or no $conf; skipped" >&2
    return 1
  fi
  local db="odoo_${id//-/_}" mods
  mods="$(modules)"
  # The container's labels (proxy routing) go back exactly as they were;
  # andrho.release says which release it runs.
  local labels=()
  while IFS= read -r l; do
    [[ -n "$l" ]] && labels+=(--label "$l")
  done < <(docker inspect -f '{{range $k, $v := .Config.Labels}}{{printf "%s=%s\n" $k $v}}{{end}}' "$name" \
    | grep -E '^(andrho\.|traefik\.)' | grep -v '^andrho\.release=')
  labels+=(--label "andrho.release=$RELEASE")

  echo "$id: release $RELEASE, upgrading $mods in $db"
  backup_one "$id" "$db" "$conf"
  run docker stop "$name" >/dev/null
  if ! run docker run --rm --network "$NETWORK" -v "odoo-$id-data:/var/lib/odoo" -v "$conf:/etc/odoo/odoo.conf:ro" \
      "$ODOO_IMAGE" odoo -c /etc/odoo/odoo.conf -d "$db" -u "$mods" --stop-after-init --log-level=warn; then
    echo "$id: upgrade FAILED; starting the old container again (the backup is there if data needs to go back: rollback-client.sh $id)" >&2
    run docker start "$name" >/dev/null
    return 1
  fi
  run docker rm "$name" >/dev/null
  run docker run -d --name "$name" --restart unless-stopped --network "$NETWORK" "${labels[@]}" \
    -v "odoo-$id-data:/var/lib/odoo" -v "$conf:/etc/odoo/odoo.conf:ro" \
    "$ODOO_IMAGE" odoo -c /etc/odoo/odoo.conf >/dev/null
  if [[ "${DRY_RUN:-}" != "1" ]]; then
    for _ in $(seq 1 60); do
      if docker exec "$name" curl -fs http://localhost:8069/web/health >/dev/null 2>&1; then
        echo "$id: ok"
        return 0
      fi
      sleep 2
    done
    echo "$id: the container doesn't answer /web/health; check docker logs $name (rollback-client.sh $id)" >&2
    return 1
  fi
}

clients() { docker ps -a --format '{{.Names}}' | grep '^odoo-' | sed 's/^odoo-//' | sort; }

case "${1:-}" in
  --all | --all-except)
    skip="${2:-}"
    failed=0
    for c in $(clients); do
      [[ "$c" == "$skip" ]] && continue
      upgrade_one "$c" || failed=1
    done
    exit "$failed"
    ;;
  *) upgrade_one "${1:?client_id, --all or --all-except <id> required}" ;;
esac

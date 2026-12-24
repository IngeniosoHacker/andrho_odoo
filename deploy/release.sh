#!/usr/bin/env bash
# Releases andrho_odoo to every client ERP on the VPS, in one command:
#
#   bash /root/andrho_odoo/deploy/release.sh            # origin/main
#   REF=<sha|branch> bash .../release.sh                # a given commit
#   CANARY_ONLY=1 bash .../release.sh                   # stop after the test client
#   DRY_RUN=1 bash .../release.sh                       # print, change nothing
#
# 1. Brings $SRC (a clone of andrho_odoo) to the commit and builds the image
#    andrho-odoo:<sha>, labeled andrho.release=<sha>.
# 2. Keeps the image clients run today as andrho-odoo:19.0-prev and points
#    andrho-odoo:19.0 (what provision-client.sh uses for new clients) to the
#    new one.
# 3. Installs this repo's deploy scripts in /opt/andrho/VPS/odoo/, so the
#    VPS runs the reviewed version.
# 4. Upgrades the test client ($CANARY, AndRho's own ERP) with a backup
#    first. If it fails, andrho-odoo:19.0 goes back to the previous image
#    and nothing else is touched.
# 5. Upgrades every other client (each one backed up first).
#
# Every step is logged to /opt/andrho/releases.log.
set -euo pipefail
SRC="${SRC:-/root/andrho_odoo}"
REF="${REF:-origin/main}"
ANDRHO_DIR="${ANDRHO_DIR:-/opt/andrho}"
CANARY="${CANARY:-andrho}"
IMAGE_REPO="andrho-odoo"
TAG="19.0"
LOG="$ANDRHO_DIR/releases.log"

run() {
  if [[ "${DRY_RUN:-}" == "1" ]]; then echo "dry run: $*"; else "$@"; fi
}
log() {
  if [[ "${DRY_RUN:-}" == "1" ]]; then echo "dry run: $*"; else echo "$(date -u +%FT%TZ) $*" | tee -a "$LOG"; fi
}

git -C "$SRC" fetch -q origin
SHA="$(git -C "$SRC" rev-parse --short "$REF")"
log "release $SHA ($REF): start"
run git -C "$SRC" checkout -q --detach "$SHA"

run docker build -q --label "andrho.release=$SHA" -t "$IMAGE_REPO:$SHA" "$SRC"
if docker image inspect "$IMAGE_REPO:$TAG" >/dev/null 2>&1; then
  run docker tag "$IMAGE_REPO:$TAG" "$IMAGE_REPO:$TAG-prev"
fi
run docker tag "$IMAGE_REPO:$SHA" "$IMAGE_REPO:$TAG"

run install -m 755 "$SRC/deploy/upgrade-client.sh" "$SRC/deploy/rollback-client.sh" "$ANDRHO_DIR/VPS/odoo/"

# AndRho's modules in this commit (what -u upgrades), read from git so a
# dry run doesn't need the image.
UPGRADE_MODULES="$(git -C "$SRC" ls-tree -r --name-only "$SHA" addons | sed -n 's|^addons/\([^/]*\)/__manifest__.py$|\1|p' | paste -sd, -)"
export RELEASE="$SHA" DRY_RUN="${DRY_RUN:-}" UPGRADE_MODULES
UPGRADE="$ANDRHO_DIR/VPS/odoo/upgrade-client.sh"
[[ "${DRY_RUN:-}" == "1" ]] && UPGRADE="$SRC/deploy/upgrade-client.sh"

if ! bash "$UPGRADE" "$CANARY"; then
  log "release $SHA: test client $CANARY FAILED; $IMAGE_REPO:$TAG back to the previous image, nobody else touched"
  run docker tag "$IMAGE_REPO:$TAG-prev" "$IMAGE_REPO:$TAG"
  exit 1
fi
log "release $SHA: test client $CANARY ok"
if [[ "${CANARY_ONLY:-}" == "1" ]]; then
  log "release $SHA: stopped after the test client (CANARY_ONLY); the rest: bash $UPGRADE --all-except $CANARY"
  exit 0
fi
if bash "$UPGRADE" --all-except "$CANARY"; then
  log "release $SHA: every client ok"
else
  log "release $SHA: some clients FAILED (see above); they kept their old container. rollback-client.sh <id> if a database needs to go back"
  exit 1
fi

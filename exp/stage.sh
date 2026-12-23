#!/usr/bin/env bash
# stage.sh: copy only what a run needs into a small folder (to upload to a fresh VM)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd); DST=${1:-$ROOT/stage}
mkdir -p "$DST"
rsync -a --delete --exclude runs --exclude site --exclude .git --exclude '__pycache__' \
  "$ROOT/referee" "$ROOT/seat" "$ROOT/fairseat" "$ROOT/rules" "$ROOT/exp" "$DST/"
mkdir -p "$DST/.secrets" "$DST/runs" "$DST/site"; chmod 700 "$DST/.secrets"; cp "$ROOT/site/seat.js" "$DST/site/"
echo "$DST"

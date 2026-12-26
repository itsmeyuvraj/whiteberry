#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}/relay-server"

ADDR="${BBM_RELAY_ADDR:-:8443}"
DATA_DIR="${BBM_RELAY_DATA_DIR:-${ROOT_DIR}/relay-server/data}"

echo "==> Starting BBM Silicon WebSocket Relay on ${ADDR} (data=${DATA_DIR})"
exec go run ./cmd/server -addr "${ADDR}" -data-dir "${DATA_DIR}" "$@"

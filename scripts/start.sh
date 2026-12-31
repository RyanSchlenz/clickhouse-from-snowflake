#!/bin/bash
# Start the Colima VM (if needed) and the ClickHouse container.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
docker info >/dev/null 2>&1 || colima start --profile ch --runtime docker --vm-type vz \
  --cpu 4 --memory 4 --disk 20 --mount "$PWD:w" --mount-inotify=false --activate=false
if docker container inspect clickhouse >/dev/null 2>&1; then
  docker start clickhouse >/dev/null
else
  # Ports bind to localhost only; the default user has no password (local eval).
  docker run -d --name clickhouse --ulimit nofile=262144:262144 \
    -p 127.0.0.1:8123:8123 -p 127.0.0.1:9000:9000 \
    -e CLICKHOUSE_SKIP_USER_SETUP=1 \
    -v clickhouse-data:/var/lib/clickhouse \
    clickhouse/clickhouse-server@sha256:09752fcff42ad5e71c0f1f4db2048557633225f81a0b55aa5cdd4b96937cbf45 >/dev/null
fi
for _ in $(seq 1 120); do
  ch -q "SELECT 1" >/dev/null 2>&1 && { ch -q "SELECT 'ClickHouse ' || version() || ' is up'"; exit 0; }
  sleep 0.5
done
echo "ClickHouse did not become ready" >&2; docker logs --tail 30 clickhouse >&2; exit 1

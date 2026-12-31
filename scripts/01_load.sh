#!/bin/bash
# usage: scripts/01_load.sh <csv path>   Times three clean loads from local disk.
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh
chmod a+r "$1"; docker cp -q "$1" clickhouse:/var/lib/clickhouse/user_files/pp_10m.csv
# (image has no chown; the file only needs to be world-readable)
for run in 1 2 3; do ch --multiquery < sql/01_load_raw.sql; done
ch -q "SYSTEM FLUSH LOGS"
echo "== load runs"
ch -q "SELECT query_duration_ms/1000 AS sec, written_rows, round(written_rows/(query_duration_ms/1000)) AS rows_per_sec, formatReadableSize(memory_usage) AS peak_mem FROM system.query_log WHERE type='QueryFinish' AND log_comment='step1_load' AND query_kind='Insert' ORDER BY event_time_microseconds DESC LIMIT 3 FORMAT PrettyCompact"
echo "== size"
ch -q "SELECT sum(rows) AS rows, count() AS parts, formatReadableSize(sum(data_uncompressed_bytes)) AS uncompressed, formatReadableSize(sum(data_compressed_bytes)) AS compressed, round(sum(data_uncompressed_bytes)/sum(data_compressed_bytes),2) AS ratio, formatReadableSize(sum(bytes_on_disk)) AS on_disk FROM system.parts WHERE active AND database='eval' AND table='raw_price_paid' FORMAT PrettyCompact"
echo "== profile"
ch -q "SELECT count() AS rows, uniqExact(transaction_id) AS ids, min(transfer_date) AS min_d, max(transfer_date) AS max_d, countIf(postcode='') AS no_postcode, countIf(toUInt32OrNull(price) IS NULL) AS bad_price, countIf(toDateTimeOrNull(transfer_date||':00') IS NULL) AS bad_date, groupUniqArray(record_status) AS statuses, groupUniqArray(property_type) AS types, groupUniqArray(duration) AS durations FROM eval.raw_price_paid FORMAT Vertical"

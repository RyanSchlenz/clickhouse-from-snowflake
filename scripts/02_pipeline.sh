#!/bin/bash
# Step 2: staging + incremental (ReplacingMergeTree) pipeline, with measurements.
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh
q()  { ch -q "$1"; }
t()  { echo "-- $1"; ch -q "SYSTEM FLUSH LOGS"; ch -q "SELECT query_duration_ms/1000 AS sec, written_rows, read_rows FROM system.query_log WHERE type='QueryFinish' AND log_comment='$1' ORDER BY event_time_microseconds DESC LIMIT 1 FORMAT TSVWithNames"; }
size(){ q "SELECT table, sum(rows) rows, count() parts, formatReadableSize(sum(data_compressed_bytes)) compressed, formatReadableSize(sum(data_uncompressed_bytes)) uncompressed FROM system.parts WHERE active AND database='eval' AND table IN ($1) GROUP BY table ORDER BY table FORMAT PrettyCompactMonoBlock"; }
counts(){ q "SELECT (SELECT count() FROM eval.inc_price_paid) AS count_plain, (SELECT count() FROM eval.inc_price_paid FINAL) AS count_final, (SELECT uniqExact(transaction_id) FROM eval.inc_price_paid) AS distinct_ids, (SELECT count() FROM system.parts WHERE active AND database='eval' AND table='inc_price_paid') AS parts FORMAT PrettyCompactMonoBlock"; }
bench(){ # $1 label
  for r in 1 2 3; do
    ch -q "SELECT count(), sum(price) FROM eval.inc_price_paid SETTINGS optimize_use_projections=0, optimize_use_implicit_projections=0, log_comment='b_plain_$1'" >/dev/null
    ch -q "SELECT count(), sum(price) FROM eval.inc_price_paid FINAL SETTINGS log_comment='b_final_$1'" >/dev/null
    ch -q "SELECT count(), sum(p) FROM (SELECT transaction_id, argMax(price, _version) p FROM eval.inc_price_paid GROUP BY transaction_id) SETTINGS log_comment='b_argmax_$1'" >/dev/null
  done
  ch -q "SYSTEM FLUSH LOGS"
  q "SELECT replaceRegexpOne(log_comment,'_[^_]+\$','') AS method, groupArray(query_duration_ms) AS runs_ms, median(query_duration_ms) AS median_ms, formatReadableSize(max(memory_usage)) AS peak_mem FROM system.query_log WHERE type='QueryFinish' AND log_comment LIKE 'b\\_%\\_$1' GROUP BY method ORDER BY median_ms FORMAT PrettyCompactMonoBlock"
}

echo "===== 1. staging build (full, via high-water mark)"
q "DROP TABLE IF EXISTS eval.stg_price_paid SYNC"; q "DROP TABLE IF EXISTS eval.inc_price_paid SYNC"; q "DROP TABLE IF EXISTS eval.inc_bad_key SYNC"
[ "$(q "SELECT count() FROM system.columns WHERE database='eval' AND table='raw_price_paid' AND name='_ingested_at'")" = 0 ] && ch --multiquery < sql/02a_raw_ingested_at.sql
echo "-- reset: remove change batches from earlier runs"
q "ALTER TABLE eval.raw_price_paid DELETE WHERE _ingested_at > '2026-12-19 00:00:00' SETTINGS mutations_sync = 2"
q "SELECT _ingested_at, count() FROM eval.raw_price_paid GROUP BY 1 FORMAT TSV"
ch --multiquery < sql/02b_staging.sql
ch --multiquery < sql/02c_staging_load.sql; t step2_stg_load
size "'raw_price_paid','stg_price_paid'"

echo "===== 2. incremental initial load"
ch --multiquery < sql/02d_incremental.sql
ch --multiquery < sql/02e_incremental_load.sql; t step2_inc_load
counts

echo "===== 3. change batch: 50k changed + 50k new rows land in raw"
ch --multiquery < sql/02f_change_batch.sql
q "SELECT record_status, count() rows, uniqExact(transaction_id) ids, countIf(transaction_id IN (SELECT transaction_id FROM eval.raw_price_paid WHERE _ingested_at='2026-12-19 00:00:00')) existing_ids FROM eval.raw_price_paid WHERE _ingested_at > '2026-12-19 00:00:00' GROUP BY 1 FORMAT PrettyCompactMonoBlock"
ch --multiquery < sql/02c_staging_load.sql; t step2_stg_load
ch --multiquery < sql/02e_incremental_load.sql; t step2_inc_load

echo "===== 4. dedup right after the batch (no merge yet)"
counts
ID=$(q "SELECT transaction_id FROM eval.stg_price_paid WHERE record_status='C' LIMIT 1")
echo "-- one changed id, plain vs FINAL"
q "SELECT * FROM (SELECT 'plain' AS read, price, record_status, _version FROM eval.inc_price_paid WHERE transaction_id='$ID' UNION ALL SELECT 'FINAL' AS read, price, record_status, _version FROM eval.inc_price_paid FINAL WHERE transaction_id='$ID') ORDER BY read DESC, _version FORMAT PrettyCompactMonoBlock"
echo "-- query cost: plain scan (wrong: double counts) vs FINAL vs argMax; plain has the stats shortcut disabled so it really scans"
bench before_merge

echo "===== 5. force the merge"
q "OPTIMIZE TABLE eval.inc_price_paid FINAL SETTINGS log_comment='step2_optimize'"; t step2_optimize
counts
bench after_merge
size "'stg_price_paid','inc_price_paid'"

echo "===== 6. reruns"
ch --multiquery < sql/02e_incremental_load.sql; t step2_inc_load
echo "-- replay the whole batch again (same _version), as if the watermark were lost"
q "INSERT INTO eval.inc_price_paid SELECT * EXCEPT _ingested_at, _ingested_at, 0 FROM eval.stg_price_paid WHERE _ingested_at > '2026-12-19 00:00:00'"
counts

echo "===== 7. pitfall: sorting key that is not just the business key"
q "CREATE TABLE eval.inc_bad_key AS eval.inc_price_paid ENGINE = ReplacingMergeTree(_version, _is_deleted) ORDER BY (transfer_date, transaction_id)"
q "INSERT INTO eval.inc_bad_key SELECT * FROM eval.inc_price_paid FINAL WHERE cityHash64(transaction_id) % 10 = 0"
echo "-- 1,000 corrections that move transfer_date by +1 day (newer version)"
q "INSERT INTO eval.inc_bad_key SELECT * REPLACE (transfer_date + 1 AS transfer_date, now64(3) AS _version) FROM eval.inc_bad_key FINAL LIMIT 1000"
q "OPTIMIZE TABLE eval.inc_bad_key FINAL"
q "SELECT count() AS rows_after_final_merge, uniqExact(transaction_id) AS distinct_ids, count() - uniqExact(transaction_id) AS stale_duplicates FROM eval.inc_bad_key FINAL FORMAT PrettyCompactMonoBlock"
q "DROP TABLE eval.inc_bad_key SYNC"

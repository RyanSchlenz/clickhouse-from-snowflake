#!/bin/bash
# Step 4: time the aggregate 5x on each variant; checks results against the correct (FINAL) answer.
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh
q() { ch -q "$1"; }
sqlfor() { sed -e "s/{table}/$1/" -e "s/{final}/$2/" sql/04_aggregate.sql | grep -v '^--'; }
bench() { # label table final
  for r in 1 2 3 4 5; do ch --log_comment="s4_$1" -q "$(sqlfor "$2" "$3") FORMAT Null"; done
  ch -q "SYSTEM FLUSH LOGS"
  q "SELECT '$1' AS variant, groupArray(query_duration_ms) AS runs_ms, median(query_duration_ms) AS median_ms, formatReadableQuantity(any(read_rows)) AS rows_read, formatReadableSize(any(read_bytes)) AS bytes_read, formatReadableQuantity(round(any(read_rows)/(median(query_duration_ms)/1000))) AS rows_per_s, formatReadableSize(max(memory_usage)) AS peak_mem FROM (SELECT * FROM system.query_log WHERE type='QueryFinish' AND log_comment='s4_$1' ORDER BY event_time_microseconds DESC LIMIT 5) FORMAT TSV"
}
fingerprint() { ch -q "SELECT count() AS n_groups, sum(sales) AS total_sales, sum(avg_price*sales) AS price_weighted FROM ($(sqlfor "$1" "$2")) FORMAT TSV"; }

q "OPTIMIZE TABLE eval.inc_price_paid FINAL"
echo -e "variant\truns_ms\tmedian_ms\trows_read\tbytes_read\trows_per_s\tpeak_mem"
bench stg_plain           eval.stg_price_paid ""
bench inc_plain_merged    eval.inc_price_paid ""
bench inc_final_merged    eval.inc_price_paid FINAL
echo "-- correctness on the merged table: groups / total sales / price-weighted sum"
echo "inc FINAL (correct): $(fingerprint eval.inc_price_paid FINAL)"
echo "inc plain:           $(fingerprint eval.inc_price_paid '')"
echo "stg plain:           $(fingerprint eval.stg_price_paid '')"

echo "-- add a fresh 50k-row change batch (unmerged part), like right after a load"
q "INSERT INTO eval.inc_price_paid SELECT * REPLACE (price + 1 AS price, now64(3) AS _version) FROM eval.inc_price_paid FINAL WHERE cityHash64(transaction_id) % 200 = 50"
q "SELECT count() AS parts FROM system.parts WHERE active AND database='eval' AND table='inc_price_paid' FORMAT TSV"
bench inc_plain_unmerged  eval.inc_price_paid ""
bench inc_final_unmerged  eval.inc_price_paid FINAL
echo "inc FINAL (correct): $(fingerprint eval.inc_price_paid FINAL)"
echo "inc plain:           $(fingerprint eval.inc_price_paid '')"
echo "-- sample output (first 5 rows, FINAL)"
ch -q "$(sqlfor eval.inc_price_paid FINAL) LIMIT 5 FORMAT PrettyCompactMonoBlock"

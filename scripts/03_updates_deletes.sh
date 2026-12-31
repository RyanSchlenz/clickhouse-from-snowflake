#!/bin/bash
# Step 3: updates and deletes, and what replaces Snowflake's MERGE.
# A = eval.inc_price_paid (ReplacingMergeTree(_version, _is_deleted) ORDER BY transaction_id)
# B = eval.mt_price_paid  (plain MergeTree)
# Each op runs on 1 row and on one ~50k-row ID set (cityHash64(id) % 200 = k, a different k per op).
set -uo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh
q()   { ch -q "$1"; }
# run <label> <sql>: run with a log_comment, print duration / rows from query_log, or the error
run() { local out; if out=$(ch --log_comment="$1" -q "$2" 2>&1); then
          ch -q "SYSTEM FLUSH LOGS"
          printf '%-34s ' "$1"; q "SELECT concat(toString(query_duration_ms), ' ms, written_rows=', toString(written_rows)) FROM system.query_log WHERE type='QueryFinish' AND log_comment='$1' ORDER BY event_time_microseconds DESC LIMIT 1"
        else printf '%-34s ERROR: %s\n' "$1" "$(echo "$out" | grep -o 'Code: [0-9]*\. DB::Exception: [^(]*' | head -1 | cut -c1-230)"; fi; }
S() { echo "cityHash64(transaction_id) % 200 = $1"; }           # ~50k-row ID set k
ONE() { q "SELECT transaction_id FROM eval.inc_price_paid FINAL WHERE $(S $1) ORDER BY transaction_id LIMIT 1"; }
A_state(){ q "SELECT '$1' AS check, count() AS plain_rows, (SELECT count() FROM eval.inc_price_paid FINAL) AS final_rows FROM eval.inc_price_paid FORMAT TSVWithNames"; }

echo "===== setup: merge A to a clean baseline; build B (MergeTree, lightweight-update ready) from A"
q "OPTIMIZE TABLE eval.inc_price_paid FINAL"
q "DROP TABLE IF EXISTS eval.mt_price_paid SYNC"
q "CREATE TABLE eval.mt_price_paid AS eval.inc_price_paid ENGINE = MergeTree ORDER BY transaction_id SETTINGS enable_block_number_column = 1, enable_block_offset_column = 1"
q "INSERT INTO eval.mt_price_paid SELECT * FROM eval.inc_price_paid FINAL"
q "OPTIMIZE TABLE eval.mt_price_paid FINAL"
q "SELECT table, engine_full FROM system.tables WHERE database='eval' AND name IN ('inc_price_paid','mt_price_paid') FORMAT TSV" | cut -c1-200
A_state baseline; q "SELECT 'B baseline', count() FROM eval.mt_price_paid FORMAT TSV"

echo; echo "===== A. ReplacingMergeTree: UPDATE = insert a newer version"
ID=$(ONE 20)
run A_upd_insert_1row     "INSERT INTO eval.inc_price_paid SELECT * REPLACE (price + 1 AS price, now64(3) AS _version) FROM eval.inc_price_paid FINAL WHERE transaction_id = '$ID'"
run A_upd_insert_50k      "INSERT INTO eval.inc_price_paid SELECT * REPLACE (price + 1 AS price, now64(3) AS _version) FROM eval.inc_price_paid FINAL WHERE $(S 21)"
A_state after_insert_updates
q "SELECT 'one id, plain read' AS r, count() rows, groupArray(price) prices FROM eval.inc_price_paid WHERE transaction_id='$ID' UNION ALL SELECT 'one id, FINAL', count(), groupArray(price) FROM eval.inc_price_paid FINAL WHERE transaction_id='$ID' FORMAT TSVWithNames"

echo; echo "===== A. ReplacingMergeTree: DELETE = insert a tombstone (_is_deleted = 1)"
ID=$(ONE 22)
run A_del_tombstone_1row  "INSERT INTO eval.inc_price_paid SELECT * REPLACE (now64(3) AS _version, 1 AS _is_deleted) FROM eval.inc_price_paid FINAL WHERE transaction_id = '$ID'"
run A_del_tombstone_50k   "INSERT INTO eval.inc_price_paid SELECT * REPLACE (now64(3) AS _version, 1 AS _is_deleted) FROM eval.inc_price_paid FINAL WHERE $(S 23)"
A_state after_tombstones
q "SELECT 'tombstoned id: plain rows' AS r, count() FROM eval.inc_price_paid WHERE transaction_id='$ID' UNION ALL SELECT 'tombstoned id: FINAL rows', count() FROM eval.inc_price_paid FINAL WHERE transaction_id='$ID' FORMAT TSV"
run A_optimize_final      "OPTIMIZE TABLE eval.inc_price_paid FINAL"
q "SELECT 'after OPTIMIZE FINAL: physical tombstones' AS r, countIf(_is_deleted=1) FROM eval.inc_price_paid FORMAT TSV"
run A_optimize_cleanup    "OPTIMIZE TABLE eval.inc_price_paid FINAL CLEANUP"
q "SELECT 'after OPTIMIZE FINAL CLEANUP: physical tombstones' AS r, countIf(_is_deleted=1) FROM eval.inc_price_paid FORMAT TSV"
A_state after_merges

echo; echo "===== A. ReplacingMergeTree: in-place statements"
run A_lw_update_1row      "UPDATE eval.inc_price_paid SET price = price + 1 WHERE transaction_id = '$(ONE 24)'"
run A_lw_delete_1row      "DELETE FROM eval.inc_price_paid WHERE transaction_id = '$(ONE 25)'"
run A_lw_delete_50k       "DELETE FROM eval.inc_price_paid WHERE $(S 26)"
run A_alter_update_50k    "ALTER TABLE eval.inc_price_paid UPDATE price = price + 1 WHERE $(S 27) SETTINGS mutations_sync = 2"
A_state after_inplace

echo; echo "===== B. MergeTree: lightweight UPDATE / DELETE (patch parts / row mask)"
ID=$(ONE 30)
run B_lw_update_1row      "UPDATE eval.mt_price_paid SET price = price + 1 WHERE transaction_id = '$ID'"
q "SELECT 'B updated id: rows, price delta vs A' AS r, count(), any(price) - (SELECT price FROM eval.inc_price_paid FINAL WHERE transaction_id='$ID') FROM eval.mt_price_paid WHERE transaction_id='$ID' FORMAT TSV"
run B_lw_update_50k       "UPDATE eval.mt_price_paid SET price = price + 1 WHERE $(S 31)"
ID=$(ONE 32)
run B_lw_delete_1row      "DELETE FROM eval.mt_price_paid WHERE transaction_id = '$ID'"
q "SELECT 'B deleted id: rows' AS r, count() FROM eval.mt_price_paid WHERE transaction_id='$ID' FORMAT TSV"
run B_lw_delete_50k       "DELETE FROM eval.mt_price_paid WHERE $(S 33)"
q "SELECT 'B patch parts / masked rows', (SELECT count() FROM system.parts WHERE active AND database='eval' AND table='mt_price_paid' AND part_name LIKE 'patch%'), (SELECT sum(rows) FROM system.parts WHERE active AND database='eval' AND table='mt_price_paid') - (SELECT count() FROM eval.mt_price_paid) FORMAT TSV"

echo; echo "===== B. MergeTree: ALTER mutations (rewrite parts)"
run B_alter_update_1row   "ALTER TABLE eval.mt_price_paid UPDATE price = price + 1 WHERE transaction_id = '$(ONE 34)' SETTINGS mutations_sync = 2"
run B_alter_update_50k    "ALTER TABLE eval.mt_price_paid UPDATE price = price + 1 WHERE $(S 35) SETTINGS mutations_sync = 2"
run B_alter_delete_1row   "ALTER TABLE eval.mt_price_paid DELETE WHERE transaction_id = '$(ONE 36)' SETTINGS mutations_sync = 2"
run B_alter_delete_50k    "ALTER TABLE eval.mt_price_paid DELETE WHERE $(S 37) SETTINGS mutations_sync = 2"
echo "-- async mutation: is the change visible right after the statement returns?"
ID=$(ONE 38)
q "ALTER TABLE eval.mt_price_paid DELETE WHERE transaction_id = '$ID' SETTINGS mutations_sync = 0"
q "SELECT 'rows for id right after async ALTER DELETE' AS r, count() FROM eval.mt_price_paid WHERE transaction_id='$ID' FORMAT TSV"

echo; echo "===== B. MERGE replacement on MergeTree: INSERT changed rows, then DELETE older copies"
run B_upsert_insert_50k   "INSERT INTO eval.mt_price_paid SELECT * REPLACE (price + 7 AS price, now64(3) AS _version) FROM eval.mt_price_paid WHERE $(S 40)"
q "SELECT 'between the two statements: dup keys' AS r, count() - uniqExact(transaction_id) FROM eval.mt_price_paid FORMAT TSV"
run B_upsert_cleanup_50k  "DELETE FROM eval.mt_price_paid WHERE (transaction_id, _version) IN (SELECT transaction_id, _version FROM eval.mt_price_paid WHERE transaction_id IN (SELECT transaction_id FROM eval.mt_price_paid GROUP BY transaction_id HAVING count() > 1) ORDER BY transaction_id, _version DESC LIMIT 1000000000 OFFSET 1 BY transaction_id)"
q "SELECT 'after cleanup: dup keys' AS r, count() - uniqExact(transaction_id) FROM eval.mt_price_paid FORMAT TSV"

echo; echo "===== What Snowflake-style statements do"
run X_merge_into          "MERGE INTO eval.mt_price_paid t USING (SELECT * FROM eval.inc_price_paid FINAL LIMIT 10) s ON t.transaction_id = s.transaction_id WHEN MATCHED THEN UPDATE SET price = s.price WHEN NOT MATCHED THEN INSERT *"
run X_update_from_join    "UPDATE eval.mt_price_paid t SET price = s.price FROM (SELECT transaction_id, price FROM eval.inc_price_paid FINAL LIMIT 10) s WHERE t.transaction_id = s.transaction_id"
echo "-- transactions: BEGIN; INSERT; ROLLBACK in one session"
before=$(q "SELECT count() FROM eval.mt_price_paid")
out=$(ch --multiquery -q "BEGIN TRANSACTION; INSERT INTO eval.mt_price_paid SELECT * FROM eval.mt_price_paid LIMIT 5; ROLLBACK;" 2>&1 | grep -o 'Code: [0-9]*\. DB::Exception: [^(]*' | head -1 | cut -c1-200)
echo "BEGIN/ROLLBACK: ${out:-no error}; rows before=$before after=$(q "SELECT count() FROM eval.mt_price_paid")"
q "SELECT name, value FROM system.server_settings WHERE name ILIKE '%transaction%' FORMAT TSV" | head -5

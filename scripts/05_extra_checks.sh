#!/bin/bash
# Step 5: four small checks:
# table cloning, time-travel syntax, the alias trap, and a now64() default that
# is recomputed on read. Output goes to results/05_extra_checks.log.
set -uo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
mkdir -p results
q() { echo; echo "-- $1"; shift; ch --time "$@" 2>&1 | cut -c1-260; }
{
ch -q "DROP DATABASE IF EXISTS eval_checks SYNC"; ch -q "CREATE DATABASE eval_checks"

echo "## 1. Cloning"
q "disk space in use before, MB" -q "SELECT round((total_space - free_space) / 1e6) FROM system.disks WHERE name = 'default'"
q "clone the 10M-row staging table (time in seconds on the last line)" -q "CREATE TABLE eval_checks.stg_clone CLONE AS eval.stg_price_paid"
q "rows in the clone" -q "SELECT count() FROM eval_checks.stg_clone"
q "disk space in use after, MB (hard-linked files are not stored twice)" -q "SELECT round((total_space - free_space) / 1e6) FROM system.disks WHERE name = 'default'"
q "size of the clone as ClickHouse reports it" -q "SELECT formatReadableSize(sum(bytes_on_disk)) FROM system.parts WHERE active AND database = 'eval_checks'"

echo; echo "## 2. Time travel syntax"
q "Snowflake-style AT(OFFSET)" -q "SELECT count() FROM eval.stg_price_paid AT(OFFSET => -60)"
q "SQL-standard FOR SYSTEM_TIME AS OF" -q "SELECT count() FROM eval.stg_price_paid FOR SYSTEM_TIME AS OF now() - 60"

echo; echo "## 3. Alias trap"
q "filter on a column that a SELECT alias shadows: other databases return 1 row" -q "SELECT upper(s) AS s FROM (SELECT 'a' AS s) WHERE s = 'a'"
q "same query with prefer_column_name_to_alias = 1" -q "SELECT upper(s) AS s FROM (SELECT 'a' AS s) WHERE s = 'a' SETTINGS prefer_column_name_to_alias = 1"
q "aggregate aliased to its own column name, then reused" -q "SELECT sum(x) AS x, max(x) AS biggest FROM (SELECT number AS x FROM numbers(10))"
q "same query with prefer_column_name_to_alias = 1" -q "SELECT sum(x) AS x, max(x) AS biggest FROM (SELECT number AS x FROM numbers(10)) SETTINGS prefer_column_name_to_alias = 1"

echo; echo "## 4. now64() default on a column added later"
ch -q "CREATE TABLE eval_checks.t (id UInt8) ENGINE = MergeTree ORDER BY id"
ch -q "INSERT INTO eval_checks.t VALUES (1)"
ch -q "ALTER TABLE eval_checks.t ADD COLUMN added_at DateTime64(3) DEFAULT now64(3)"
q "first read" -q "SELECT added_at FROM eval_checks.t"
sleep 2
q "second read, two seconds later (a stored value would not change)" -q "SELECT added_at FROM eval_checks.t"

ch -q "DROP DATABASE eval_checks SYNC"
} > results/05_extra_checks.log 2>&1
cat results/05_extra_checks.log

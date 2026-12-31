# ClickHouse for Snowflake people

A small, hands-on ClickHouse lab from someone who has mostly worked in Snowflake. It loads 10 million rows, builds a two-layer pipeline, then tries the things a Snowflake user reaches for first: incremental loads, updates, deletes, `MERGE`, cloning and time travel.

Everything ran on a laptop with public data.

## What I found

| Coming from Snowflake | In ClickHouse (26.12.1) |
|---|---|
| `MERGE` | Not supported. Insert the new version of a row and clean up the old one later. |
| One table type | You pick a table engine. `ReplacingMergeTree` drops older copies of a key, but only when it merges in the background. |
| One row per key after a load | Add `FINAL` to the query, or you can get both the old and new versions. |
| Clustering key, optional | `ORDER BY`, chosen when you create the table. In a `ReplacingMergeTree` it's also the de-duplication key. |
| Zero-copy clone | `CREATE TABLE ... CLONE AS`. 10M rows took under 0.2 s. |
| Time travel | None for native tables. |
| Transactions | Experimental and off by default. |

### Numbers

| Step | Result |
|---|---|
| Load 10M CSV rows (1.75 GB) | 16.7 s, 470 MiB on disk |
| Move a 100K-row batch through both layers | 0.4 s |
| County by year aggregate with an exact median, `FINAL`, merged table | 0.9 s |
| The same query right after a load, before a merge | 3.9 s |
| Update about 50K rows by inserting new versions | 1.2 s |
| Lightweight `DELETE FROM`, about 50K rows | 0.5 s |
| `ALTER TABLE ... DELETE`, one row | 6.8 s |

### Traps worth knowing

- **Don't put a column that can change in the `ORDER BY` of a `ReplacingMergeTree`.** I moved the date on 1,000 rows and got 1,000 stale duplicates that never merged away.
- **An alias hides a column with the same name.** `SELECT upper(s) AS s ... WHERE s = 'a'` filters on the new value. Filter in a subquery, or set `prefer_column_name_to_alias = 1`.
- **A `now64()` default on an added column is recalculated on every read** until you materialize it. Don't use one as a load watermark.
- **A high-water-mark load skips rows that arrive late** with an older timestamp. This lab keeps the filter simple, so add a look-back window for real use.

## Run it

You need Docker. The scripts use [Colima](https://github.com/abiosoft/colima) on macOS. If you use Docker Desktop, delete the two `DOCKER_` lines in `scripts/env.sh`.

1. Download `pp-complete.csv` from the [UK Price Paid Data page](https://www.gov.uk/government/statistical-data-sets/price-paid-data-downloads) and keep the first 10 million rows: `head -n 10000000 pp-complete.csv > pp_10m.csv`
2. Run the scripts in order, once each:

```bash
scripts/start.sh
scripts/01_load.sh pp_10m.csv
scripts/02_pipeline.sh
scripts/03_updates_deletes.sh
scripts/04_aggregate.sh
scripts/05_extra_checks.sh
```

| Script | What it does |
|---|---|
| `01_load.sh` | Loads the CSV three times and reports time and size |
| `02_pipeline.sh` | Builds staging and an incremental `ReplacingMergeTree`, then lands a batch of changes |
| `03_updates_deletes.sh` | Times each way to update and delete, and shows what `MERGE` and transactions do |
| `04_aggregate.sh` | Times one aggregate with and without `FINAL` |
| `05_extra_checks.sh` | Cloning, time travel, and the alias and `now64()` traps |

## Also tested with Coalesce

I built the same pipeline in [Coalesce](https://coalesce.io) Desktop with its ClickHouse package: staging, incremental facts and a Type 2 dimension. That part isn't in this repo.

## Limits

- One ClickHouse node on an 8 GB laptop. It says nothing about ClickHouse Cloud or a cluster.
- I didn't run the same work on Snowflake, so this isn't a speed comparison.
- Timings are rough, and some are single runs.

## Data

Contains HM Land Registry data © Crown copyright and database right 2026. This data is licensed under the [Open Government Licence v3.0](https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/). The data isn't included here.

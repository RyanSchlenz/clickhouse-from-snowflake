-- ONE-TIME setup, run only if the column does not exist yet (scripts/02_pipeline.sh checks).
-- Re-running MATERIALIZE after the default becomes now64() would overwrite every row.
-- Give raw an ingestion timestamp. Existing rows get a fixed value, written to
-- disk (MATERIALIZE) so it can't drift; only then switch the default to now64().
-- (A now64() default on an unmaterialized column is recomputed on every read.)
ALTER TABLE eval.raw_price_paid
    ADD COLUMN IF NOT EXISTS _ingested_at DateTime64(3) DEFAULT toDateTime64('2026-12-19 00:00:00', 3);
ALTER TABLE eval.raw_price_paid MATERIALIZE COLUMN _ingested_at SETTINGS mutations_sync = 2;
ALTER TABLE eval.raw_price_paid
    MODIFY COLUMN _ingested_at DateTime64(3) DEFAULT now64(3);


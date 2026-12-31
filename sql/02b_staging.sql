-- Layer 1: staging. Typed, cleaned, append-only copy of raw.
-- Loaded with a high-water mark on _ingested_at, so the same statement does
-- the initial full build (empty table -> max = 1970) and every later batch.

CREATE TABLE IF NOT EXISTS eval.stg_price_paid
(
    transaction_id UUID,
    price          UInt32,
    transfer_date  Date,
    postcode       String,
    property_type  Enum8('other' = 0, 'terraced' = 1, 'semi-detached' = 2, 'detached' = 3, 'flat' = 4),
    is_new         Bool,
    duration       Enum8('unknown' = 0, 'freehold' = 1, 'leasehold' = 2),
    paon           String,
    saon           String,
    street         String,
    locality       LowCardinality(String),
    town           LowCardinality(String),
    district       LowCardinality(String),
    county         LowCardinality(String),
    ppd_category   LowCardinality(String),
    record_status  LowCardinality(String),
    _ingested_at   DateTime64(3)
)
ENGINE = MergeTree
ORDER BY (transfer_date, transaction_id);

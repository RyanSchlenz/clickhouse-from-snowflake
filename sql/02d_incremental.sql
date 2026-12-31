-- Layer 2: incremental, current-state table. One row per transaction_id.
-- ReplacingMergeTree keeps the row with the highest _version per sorting key,
-- but only when parts merge (or at read time with FINAL).
-- The sorting key IS the dedup key: it must be the business key only.
-- _is_deleted is unused here (always 0); Step 3 uses it for soft deletes.
CREATE TABLE IF NOT EXISTS eval.inc_price_paid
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
    _version       DateTime64(3),
    _is_deleted    UInt8 DEFAULT 0
)
ENGINE = ReplacingMergeTree(_version, _is_deleted)
ORDER BY transaction_id;

-- High-water-mark incremental load: only staging rows newer than what we hold.
-- No MERGE: an insert of a newer version *is* the update; dedup happens later.
INSERT INTO eval.inc_price_paid
SELECT * EXCEPT _ingested_at, _ingested_at AS _version, 0 AS _is_deleted
FROM eval.stg_price_paid
WHERE _ingested_at > (SELECT max(_version) FROM eval.inc_price_paid)
SETTINGS log_comment = 'step2_inc_load';

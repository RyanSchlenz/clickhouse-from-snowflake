INSERT INTO eval.stg_price_paid
SELECT
    toUUID(trim(BOTH '{}' FROM transaction_id)),
    toUInt32(price),
    toDate(substring(transfer_date, 1, 10)),
    trim(postcode),
    transform(property_type, ['T','S','D','F','O'], ['terraced','semi-detached','detached','flat','other'], 'other'),
    is_new = 'Y',
    transform(duration, ['F','L'], ['freehold','leasehold'], 'unknown'),
    trim(paon), trim(saon), trim(street), trim(locality), trim(town), trim(district), trim(county),
    ppd_category, record_status,
    _ingested_at
FROM eval.raw_price_paid
WHERE _ingested_at > (SELECT max(_ingested_at) FROM eval.stg_price_paid)
SETTINGS log_comment = 'step2_stg_load';

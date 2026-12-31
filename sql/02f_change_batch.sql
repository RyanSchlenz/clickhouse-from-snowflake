-- Simulated source batch landing in raw (the real file has only 'A' rows):
--   ~50,000 changes: existing IDs, price +5%, record_status 'C'
--   ~50,000 new rows: new IDs, dated 9 years later
-- Filters sit in subqueries on purpose: in ClickHouse a SELECT alias shadows a
-- same-named column in WHERE, so `REPLACE (... AS transaction_id)` + a WHERE on
-- transaction_id would filter on the *new* value (seen in testing).
INSERT INTO eval.raw_price_paid
SELECT * EXCEPT (_ingested_at) REPLACE (toString(toUInt32(toUInt32(price) * 1.05)) AS price, 'C' AS record_status), now64(3)
FROM (SELECT * FROM eval.raw_price_paid
      WHERE _ingested_at = '2026-12-19 00:00:00' AND cityHash64(transaction_id) % 200 = 0);

INSERT INTO eval.raw_price_paid
SELECT * EXCEPT (_ingested_at) REPLACE (
        '{' || upper(toString(generateUUIDv4(rowNumberInAllBlocks()))) || '}' AS transaction_id,
        toString(toDate(substring(transfer_date, 1, 10)) + INTERVAL 9 YEAR) || ' 00:00' AS transfer_date),
       now64(3)
FROM (SELECT * FROM eval.raw_price_paid
      WHERE _ingested_at = '2026-12-19 00:00:00' AND cityHash64(transaction_id) % 200 = 1);

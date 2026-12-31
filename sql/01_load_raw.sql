-- Raw landing table: every source column as String, no cleaning.
-- Source: UK HM Land Registry Price Paid Data (Open Government Licence v3.0)
-- https://www.gov.uk/government/statistical-data-sets/price-paid-data-downloads
CREATE DATABASE IF NOT EXISTS eval;

CREATE OR REPLACE TABLE eval.raw_price_paid
(
    transaction_id String, price String, transfer_date String, postcode String,
    property_type String, is_new String, duration String, paon String, saon String,
    street String, locality String, town String, district String, county String,
    ppd_category String, record_status String
)
ENGINE = MergeTree
ORDER BY tuple();

INSERT INTO eval.raw_price_paid
SELECT * FROM file('pp_10m.csv', 'CSV')
SETTINGS log_comment = 'step1_load';

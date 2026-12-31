-- Step 4: one analysis query over the full table.
-- Sales count, average and median price by county and year.
-- {table} and {final} are filled in by scripts/04_aggregate.sh.
SELECT
    county,
    toYear(transfer_date)          AS year,
    count()                        AS sales,
    round(avg(price))              AS avg_price,
    quantileExact(0.5)(price)      AS median_price
FROM {table} {final}
GROUP BY county, year
ORDER BY county, year

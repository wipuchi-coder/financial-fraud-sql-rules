CREATE TEMP VIEW mock_checks AS
SELECT 'cardholders' AS metric, count(*) AS actual, 5000 AS expected FROM public.stg_cardholders
UNION ALL SELECT 'merchants', count(*), 1200 FROM public.stg_merchants
UNION ALL SELECT 'transactions', count(*), 150000 FROM public.stg_transactions
UNION ALL SELECT 'fraud cases', count(*), 650 FROM public.stg_transactions WHERE is_fraud
UNION ALL SELECT 'UTC days', count(DISTINCT (tx_timestamp AT TIME ZONE 'UTC')::date), 90 FROM public.stg_transactions;
TABLE mock_checks;
SELECT round(100.0 * avg(is_fraud::int), 4) AS fraud_rate_pct,
       count(*) FILTER (WHERE is_fraud AND is_cross_border) AS cross_border_fraud,
       count(*) FILTER (WHERE is_fraud AND credit_utilization_pct >= 87 AND tx_hour BETWEEN 1 AND 4) AS night_limit_spikes
FROM public.stg_transactions;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM mock_checks WHERE actual <> expected)
       OR NOT EXISTS (SELECT 1 FROM public.stg_transactions WHERE is_fraud AND is_cross_border)
       OR NOT EXISTS (SELECT 1 FROM public.stg_transactions
                      WHERE is_fraud AND credit_utilization_pct >= 87 AND tx_hour BETWEEN 1 AND 4)
       OR NOT EXISTS (
           SELECT 1 FROM (
               SELECT is_fraud, tx_timestamp - lag(tx_timestamp, 2) OVER (
                   PARTITION BY cardholder_id ORDER BY tx_timestamp, transaction_id) AS elapsed
               FROM public.stg_transactions
           ) AS bursts WHERE is_fraud AND elapsed < interval '5 minutes'
       ) THEN
        RAISE EXCEPTION 'Synthetic load validation failed';
    END IF;
END
$$;

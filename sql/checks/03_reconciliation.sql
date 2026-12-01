CREATE TEMP VIEW dimensional_checks AS
WITH joined AS (
    SELECT f.*, d.date_key IS NULL OR c.cardholder_id IS NULL OR m.merchant_id IS NULL AS orphan
    FROM public.fact_transactions AS f
    LEFT JOIN public.dim_date AS d USING (date_key)
    LEFT JOIN public.dim_cardholder AS c USING (cardholder_id)
    LEFT JOIN public.dim_merchant AS m USING (merchant_id)
),
source AS (
    SELECT sum(amount) AS amount, sum(amount) FILTER (WHERE is_fraud) AS fraud_amount
    FROM public.stg_transactions
)
SELECT 'fact rows' AS metric, count(*)::numeric AS actual, 150000::numeric AS expected FROM public.fact_transactions
UNION ALL SELECT 'joined rows', count(*), 150000 FROM joined
UNION ALL SELECT 'duplicate transaction keys', count(*) - count(DISTINCT transaction_id), 0 FROM joined
UNION ALL SELECT 'missing dimensions', count(*) FILTER (WHERE orphan), 0 FROM joined
UNION ALL SELECT 'gross amount', sum(amount), (SELECT amount FROM source) FROM joined
UNION ALL SELECT 'labeled fraud amount', sum(fraud_amount), (SELECT fraud_amount FROM source) FROM joined;
TABLE dimensional_checks;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM dimensional_checks WHERE actual IS DISTINCT FROM expected) THEN
        RAISE EXCEPTION 'Dimensional reconciliation failed';
    END IF;
END
$$;

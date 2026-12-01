CREATE OR REPLACE VIEW public.dim_date AS
WITH bounds AS (
    SELECT min((tx_timestamp AT TIME ZONE 'UTC')::date) AS first_date,
           max((tx_timestamp AT TIME ZONE 'UTC')::date) AS last_date
    FROM public.stg_transactions
),
calendar AS (
    SELECT first_date + day_offset AS full_date
    FROM bounds CROSS JOIN LATERAL generate_series(0, last_date - first_date) AS day_offset
)
SELECT to_char(full_date, 'YYYYMMDD')::int AS date_key, full_date,
       extract(year FROM full_date)::int AS year, extract(month FROM full_date)::int AS month,
       extract(isodow FROM full_date)::int AS day_of_week,
       extract(isodow FROM full_date) IN (6, 7) AS is_weekend
FROM calendar;

CREATE OR REPLACE VIEW public.dim_cardholder AS
SELECT cardholder_id, account_age_days,
       CASE WHEN account_age_days < 90 THEN 'New'
            WHEN account_age_days < 365 THEN 'Established'
            ELSE 'Long-tenured' END AS tenure_tier,
       home_country, home_city, risk_segment, credit_limit
FROM public.stg_cardholders;

CREATE OR REPLACE VIEW public.dim_merchant AS
SELECT merchant_id, merchant_name, merchant_category, country, city, is_high_risk_mcc
FROM public.stg_merchants;

CREATE OR REPLACE VIEW public.fact_transactions AS
SELECT transaction_id, to_char(tx_timestamp AT TIME ZONE 'UTC', 'YYYYMMDD')::int AS date_key,
       cardholder_id, merchant_id, tx_timestamp, tx_hour, channel, amount,
       credit_utilization_pct, is_cross_border, is_fraud,
       CASE WHEN is_fraud THEN amount ELSE 0.00 END AS fraud_amount
FROM public.stg_transactions;

COMMENT ON VIEW public.fact_transactions IS 'One row per transaction in the single reporting currency.';
COMMENT ON COLUMN public.fact_transactions.fraud_amount IS 'Gross transaction value for labeled fraud. Does not account for chargeback recovery.';
COMMENT ON COLUMN public.dim_date.day_of_week IS 'ISO weekday, Monday 1 through Sunday 7.';

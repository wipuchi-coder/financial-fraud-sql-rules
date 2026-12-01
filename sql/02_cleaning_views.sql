CREATE OR REPLACE VIEW public.stg_cardholders AS
SELECT cardholder_id, account_age_days, upper(trim(home_country)) AS home_country,
       initcap(trim(home_city)) AS home_city, risk_segment, credit_limit
FROM public.cardholders;

CREATE OR REPLACE VIEW public.stg_merchants AS
SELECT merchant_id, initcap(trim(merchant_name)) AS merchant_name,
       initcap(trim(merchant_category)) AS merchant_category,
       upper(trim(country)) AS country, initcap(trim(city)) AS city, is_high_risk_mcc
FROM public.merchants;

CREATE OR REPLACE VIEW public.stg_transactions AS
SELECT t.transaction_id, t.cardholder_id, t.merchant_id, t.tx_timestamp, t.amount,
       upper(trim(t.currency)) AS currency, t.channel, t.is_fraud,
       100 * t.amount / c.credit_limit AS credit_utilization_pct,
       m.country <> c.home_country AS is_cross_border,
       extract(hour FROM t.tx_timestamp AT TIME ZONE 'UTC')::int AS tx_hour
FROM public.transactions AS t
JOIN public.stg_cardholders AS c USING (cardholder_id)
JOIN public.stg_merchants AS m USING (merchant_id);

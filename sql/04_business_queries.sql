-- Q1. Velocity / card testing
-- Business question: Which transactions complete a burst of at least three in under five minutes?
-- SQL techniques: LAG with offset 2, UTC timestamp arithmetic and EXTRACT(EPOCH).
-- Expected interpretation: the third and each subsequent qualifying event is an alert.
WITH history AS (
    SELECT transaction_id, cardholder_id, tx_timestamp, is_fraud,
           lag(tx_timestamp, 2) OVER (PARTITION BY cardholder_id ORDER BY tx_timestamp, transaction_id) AS second_prior_ts
    FROM public.fact_transactions
),
spans AS (
    SELECT *, extract(epoch FROM tx_timestamp - second_prior_ts) AS span_seconds
    FROM history
)
SELECT transaction_id, cardholder_id, tx_timestamp, span_seconds, is_fraud
FROM spans WHERE span_seconds < 300 ORDER BY cardholder_id, tx_timestamp, transaction_id;

-- Q2. Rolling amount anomalies
-- Business question: Which amounts exceed three standard deviations above recent card activity?
-- SQL techniques: AVG and sample standard deviation over the previous 20 events.
-- Expected interpretation: use at least five previous events and nonzero variance.
-- The current amount never enters its comparator.
WITH history AS (
    SELECT transaction_id, cardholder_id, tx_timestamp, amount, is_fraud,
           count(*) OVER history_20 AS history_count,
           avg(amount) OVER history_20 AS history_average,
           stddev_samp(amount) OVER history_20 AS history_stddev
    FROM public.fact_transactions
    WINDOW history_20 AS (PARTITION BY cardholder_id ORDER BY tx_timestamp, transaction_id
                          ROWS BETWEEN 20 PRECEDING AND 1 PRECEDING)
),
scores AS (
    SELECT *, (amount - history_average) / nullif(history_stddev, 0) AS z_score
    FROM history WHERE history_count >= 5
)
SELECT transaction_id, cardholder_id, tx_timestamp, amount, history_count,
       round(history_average, 2) AS history_average, round(z_score, 4) AS z_score, is_fraud
FROM scores WHERE z_score > 3.0 ORDER BY cardholder_id, tx_timestamp, transaction_id;

-- Q3. Rapid merchant-country changes
-- Business question: Which successive transactions switch merchant countries in under two hours?
-- SQL techniques: LAG of country and timestamp over the same deterministic event sequence.
-- Expected interpretation: this is a geographic jump proxy. Merchant country can
-- differ from customer location, especially in an online channel.
WITH history AS (
    SELECT f.transaction_id, f.cardholder_id, f.tx_timestamp, m.country, f.is_fraud,
           lag(m.country) OVER card_order AS prior_country,
           lag(f.tx_timestamp) OVER card_order AS prior_ts
    FROM public.fact_transactions AS f JOIN public.dim_merchant AS m USING (merchant_id)
    WINDOW card_order AS (PARTITION BY f.cardholder_id ORDER BY f.tx_timestamp, f.transaction_id)
)
SELECT transaction_id, cardholder_id, tx_timestamp, prior_country, country,
       extract(epoch FROM tx_timestamp - prior_ts) AS elapsed_seconds, is_fraud
FROM history
WHERE country <> prior_country AND tx_timestamp - prior_ts < interval '2 hours'
ORDER BY cardholder_id, tx_timestamp, transaction_id;

-- Q4. Channel and merchant-category exposure
-- Business question: Where do fraud frequency and monetary value concentrate?
-- SQL techniques: ROLLUP, GROUPING and conditional aggregation.
-- Expected interpretation: channel and overall subtotals overlap the detail rows.
SELECT CASE grouping(f.channel, m.merchant_category)
           WHEN 3 THEN 'Overall' WHEN 1 THEN 'Channel' ELSE 'Category' END AS scope,
       f.channel, m.merchant_category, count(*) AS transactions,
       count(*) FILTER (WHERE f.is_fraud) AS fraud_cases,
       round(100.0 * avg(f.is_fraud::int), 4) AS fraud_rate_pct, sum(f.fraud_amount) AS fraud_amount
FROM public.fact_transactions AS f JOIN public.dim_merchant AS m USING (merchant_id)
GROUP BY ROLLUP(f.channel, m.merchant_category)
ORDER BY grouping(f.channel, m.merchant_category), f.channel, m.merchant_category;

-- Q5. Hour-of-day fraud concentration
-- Business question: When is labeled fraud frequent relative to volume?
-- SQL techniques: a complete 24-hour spine, FILTER and a grand-total window.
-- Expected interpretation: fraud share is the percentage of all labeled cases
-- in an hour of the UTC daily cycle, across all observed days.
WITH hourly AS (
    SELECT tx_hour, count(*) AS transactions, count(*) FILTER (WHERE is_fraud) AS fraud_cases,
           sum(fraud_amount) AS fraud_amount
    FROM public.fact_transactions GROUP BY tx_hour
),
complete AS (
    SELECT h.tx_hour, coalesce(x.transactions, 0) AS transactions,
           coalesce(x.fraud_cases, 0) AS fraud_cases, coalesce(x.fraud_amount, 0.00) AS fraud_amount
    FROM generate_series(0, 23) AS h(tx_hour) LEFT JOIN hourly AS x USING (tx_hour)
)
SELECT tx_hour, transactions, fraud_cases,
       round(100.0 * fraud_cases / nullif(transactions, 0), 4) AS fraud_rate_pct,
       round(100.0 * fraud_cases / nullif(sum(fraud_cases) OVER (), 0), 4) AS fraud_share_pct,
       fraud_amount
FROM complete ORDER BY tx_hour;

-- Q6. Merchants ranked by labeled fraud incidence
-- Business question: Which merchants with adequate observed volume warrant review?
-- SQL techniques: HAVING, conditional aggregates and DENSE_RANK.
-- Expected interpretation: at least 20 transactions and one labeled fraud.
-- The top ten ranks retain ties. Incidence alone does not establish compromise.
WITH metrics AS (
    SELECT f.merchant_id, m.merchant_name, m.merchant_category, count(*) AS transactions,
           count(*) FILTER (WHERE f.is_fraud) AS fraud_cases,
           100.0 * avg(f.is_fraud::int) AS fraud_rate, sum(f.fraud_amount) AS fraud_amount
    FROM public.fact_transactions AS f JOIN public.dim_merchant AS m USING (merchant_id)
    GROUP BY f.merchant_id, m.merchant_name, m.merchant_category
    HAVING count(*) >= 20 AND bool_or(f.is_fraud)
),
ranked AS (
    SELECT *, dense_rank() OVER (ORDER BY fraud_rate DESC, fraud_amount DESC) AS merchant_rank
    FROM metrics
)
SELECT merchant_rank, merchant_id, merchant_name, merchant_category, transactions,
       fraud_cases, round(fraud_rate, 4) AS fraud_rate_pct, fraud_amount
FROM ranked WHERE merchant_rank <= 10 ORDER BY merchant_rank, merchant_id;

-- Q7. Pareto of gross fraud amounts
-- Business question: How many affected cardholders account for at least 80% of fraud value?
-- SQL techniques: aggregate by cardholder then cumulative SUM with an explicit ROWS frame.
-- Expected interpretation: the denominator is affected cardholders only. Include
-- the row that crosses the threshold. Amounts do not reflect recoveries.
WITH affected AS (
    SELECT cardholder_id, sum(fraud_amount) AS fraud_amount
    FROM public.fact_transactions WHERE is_fraud GROUP BY cardholder_id
),
running AS (
    SELECT *, row_number() OVER loss_order AS loss_rank,
           sum(fraud_amount) OVER (loss_order ROWS UNBOUNDED PRECEDING) AS cumulative_amount,
           sum(fraud_amount) OVER () AS total_amount
    FROM affected WINDOW loss_order AS (ORDER BY fraud_amount DESC, cardholder_id)
),
cutoff AS (
    SELECT *, cumulative_amount - fraud_amount < 0.80 * total_amount AS in_top_80 FROM running
)
SELECT loss_rank, cardholder_id, fraud_amount,
       round(100.0 * cumulative_amount / nullif(total_amount, 0), 4) AS cumulative_fraud_pct, in_top_80,
       count(*) FILTER (WHERE in_top_80) OVER () AS cardholders_for_80,
       round(100.0 * count(*) FILTER (WHERE in_top_80) OVER () / count(*) OVER (), 2) AS cardholder_share_pct
FROM cutoff ORDER BY loss_rank;

-- Q8. Combined rule confusion matrix
-- Business question: How many labeled frauds are detected, and what is the alert workload?
-- SQL techniques: shared chronological windows, boolean OR, conditional counts and safe ratios.
-- Expected interpretation: missing history never produces an alert by itself.
-- Precision and recall are measured against the reference label after scoring.
WITH features AS (
    SELECT f.transaction_id, f.cardholder_id, f.tx_timestamp, f.amount, m.country, f.is_fraud,
           lag(f.tx_timestamp, 2) OVER chronology AS second_prior_ts,
           lag(f.tx_timestamp) OVER chronology AS prior_ts,
           lag(m.country) OVER chronology AS prior_country,
           count(*) OVER history_20 AS history_count,
           avg(f.amount) OVER history_20 AS history_average,
           stddev_samp(f.amount) OVER history_20 AS history_stddev
    FROM public.fact_transactions AS f JOIN public.dim_merchant AS m USING (merchant_id)
    WINDOW chronology AS (PARTITION BY f.cardholder_id ORDER BY f.tx_timestamp, f.transaction_id),
           history_20 AS (chronology ROWS BETWEEN 20 PRECEDING AND 1 PRECEDING)
),
scored AS (
    SELECT is_fraud, coalesce(
           extract(epoch FROM tx_timestamp - second_prior_ts) < 300
           OR (history_count >= 5 AND (amount - history_average) / nullif(history_stddev, 0) > 3.0)
           OR (country <> prior_country AND tx_timestamp - prior_ts < interval '2 hours'), false) AS alert
    FROM features
),
counts AS (
    SELECT count(*) FILTER (WHERE alert AND is_fraud) AS tp,
           count(*) FILTER (WHERE alert AND NOT is_fraud) AS fp,
           count(*) FILTER (WHERE NOT alert AND is_fraud) AS fn,
           count(*) FILTER (WHERE NOT alert AND NOT is_fraud) AS tn
    FROM scored
)
SELECT tp, fp, fn, tn, tp + fp AS alerts,
       round(tp::numeric / nullif(tp + fp, 0), 6) AS precision,
       round(tp::numeric / nullif(tp + fn, 0), 6) AS recall
FROM counts;

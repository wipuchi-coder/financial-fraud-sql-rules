\set ON_ERROR_STOP on
-- PostgreSQL 16.16, 150,000 transactions, synthetic seed 42.
-- Eight-query survey medians (ms): Q8 1002.499, Q2 492.312, Q3 376.179,
-- Q6 367.744, Q1 350.285, Q4 153.537, Q5 103.053, Q7 10.869.
-- Each A/B/C phase below uses one warm-up and three recorded measurements.
-- Counters are root-plan blocks from the median execution. Block size: 8 KiB.
-- H/R = shared hit/read; R/W = temp read/write. Times exclude planning.
--
-- Q2 rolling amount     ms     shared H/R  temp R/W   transaction scan
--   baseline            523.958   1553/0     772/774   sequential
--   indexes only        355.809   3685/0         0/0   index-only
--   rewrite + indexes   326.575   1268/0         0/0   index-only
-- The initial hash joins and external sort feed a 150,000-row rolling window.
-- Use the narrow base-table projection with an ordered covering index; the
-- dimension joins are redundant for the rule. Time reduction: 37.67%.
--
-- Q3 geography          ms     shared H/R  temp R/W   transaction scan
--   baseline            416.109   1565/0     699/701   sequential
--   indexes only        299.684   7285/0         0/0   index-only
--   rewrite + indexes   165.071   4868/0         0/0   index-only
-- The initial plan joins merchants twice and spills the chronology sort.
-- The rewrite keeps the index order and uses one memoized merchant lookup
-- (1,200 misses plus cache hits). Time reduction: 60.33%.
--
-- Q8 rule evaluation    ms     shared H/R  temp R/W   transaction scan
--   baseline            940.022   1565/0     827/830   sequential
--   indexes only        905.686   7285/0         0/0   index-only
--   rewrite + indexes   746.344   4868/0         0/0   index-only
-- Both chronological windows need the sorted history; sorting initially spills.
-- The covering scan and memoized country lookup avoid that sort. Rolling numeric
-- statistics still process the full history and remain a cost. Reduction: 20.60%.
--
-- Index-only transaction scans recorded zero heap fetches. Shared hits increased
-- on Q3/Q8 with the ordered lookup plan, while temp I/O disappeared. The A/B/C
-- samples had zero shared reads with warm buffers, so they do not establish
-- cold-cache performance. The second index serves label-based reporting.
-- Two-way EXCEPT ALL returned zero differing rows for Q2, Q3 and Q8.

-- Local demo only. VACUUM sets visibility for index-only scans in both phases.
VACUUM (ANALYZE);
BEGIN;
-- Reset just the indexes owned by this benchmark for repeatable comparisons.
DROP INDEX IF EXISTS public.fraud_perf_card_time_cover;
DROP INDEX IF EXISTS public.fraud_perf_labeled_cardholder;

-- BASELINE
CREATE TEMP VIEW benchmark_q2 AS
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

CREATE TEMP VIEW benchmark_q3 AS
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

CREATE TEMP VIEW benchmark_q8 AS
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

\o /dev/null
\echo baseline Q2 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\o
\echo baseline Q2 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\echo baseline Q2 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\echo baseline Q2 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\o /dev/null
\echo baseline Q3 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\o
\echo baseline Q3 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\echo baseline Q3 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\echo baseline Q3 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\o /dev/null
\echo baseline Q8 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\o
\echo baseline Q8 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\echo baseline Q8 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\echo baseline Q8 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;

-- INDEXED
CREATE INDEX fraud_perf_card_time_cover ON public.transactions (cardholder_id, tx_timestamp, transaction_id)
    INCLUDE (merchant_id, amount, channel, is_fraud);
CREATE INDEX fraud_perf_labeled_cardholder ON public.transactions (cardholder_id)
    INCLUDE (amount)
    WHERE is_fraud = TRUE;
ANALYZE;
\o /dev/null
\echo indexed Q2 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\o
\echo indexed Q2 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\echo indexed Q2 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\echo indexed Q2 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q2;
\o /dev/null
\echo indexed Q3 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\o
\echo indexed Q3 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\echo indexed Q3 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\echo indexed Q3 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q3;
\o /dev/null
\echo indexed Q8 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\o
\echo indexed Q8 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\echo indexed Q8 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;
\echo indexed Q8 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM benchmark_q8;

-- OPTIMIZED
CREATE TEMP VIEW optimized_q2 AS
WITH history AS (
    SELECT transaction_id, cardholder_id, tx_timestamp, amount, is_fraud,
           count(*) OVER history_20 AS history_count,
           avg(amount) OVER history_20 AS history_average,
           stddev_samp(amount) OVER history_20 AS history_stddev
    FROM public.transactions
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

CREATE TEMP VIEW optimized_q3 AS
WITH history AS (
    SELECT f.transaction_id, f.cardholder_id, f.tx_timestamp, m.country, f.is_fraud,
           lag(m.country) OVER card_order AS prior_country,
           lag(f.tx_timestamp) OVER card_order AS prior_ts
    FROM public.transactions AS f
    -- A per-merchant lookup can preserve the covering index's event order.
    JOIN LATERAL (
        SELECT upper(trim(country)) AS country
        FROM public.merchants
        WHERE merchant_id = f.merchant_id
        OFFSET 0
    ) AS m ON true
    WINDOW card_order AS (PARTITION BY f.cardholder_id ORDER BY f.tx_timestamp, f.transaction_id)
)
SELECT transaction_id, cardholder_id, tx_timestamp, prior_country, country,
       extract(epoch FROM tx_timestamp - prior_ts) AS elapsed_seconds, is_fraud
FROM history
WHERE country <> prior_country AND tx_timestamp - prior_ts < interval '2 hours'
ORDER BY cardholder_id, tx_timestamp, transaction_id;

CREATE TEMP VIEW optimized_q8 AS
WITH features AS (
    SELECT f.transaction_id, f.cardholder_id, f.tx_timestamp, f.amount, m.country, f.is_fraud,
           lag(f.tx_timestamp, 2) OVER chronology AS second_prior_ts,
           lag(f.tx_timestamp) OVER chronology AS prior_ts,
           lag(m.country) OVER chronology AS prior_country,
           count(*) OVER history_20 AS history_count,
           avg(f.amount) OVER history_20 AS history_average,
           stddev_samp(f.amount) OVER history_20 AS history_stddev
    FROM public.transactions AS f
    -- A per-merchant lookup can preserve the covering index's event order.
    JOIN LATERAL (
        SELECT upper(trim(country)) AS country
        FROM public.merchants
        WHERE merchant_id = f.merchant_id
        OFFSET 0
    ) AS m ON true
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

\o /dev/null
\echo optimized Q2 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q2;
\o
\echo optimized Q2 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q2;
\echo optimized Q2 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q2;
\echo optimized Q2 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q2;
\o /dev/null
\echo optimized Q3 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q3;
\o
\echo optimized Q3 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q3;
\echo optimized Q3 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q3;
\echo optimized Q3 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q3;
\o /dev/null
\echo optimized Q8 0
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q8;
\o
\echo optimized Q8 1
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q8;
\echo optimized Q8 2
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q8;
\echo optimized Q8 3
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM optimized_q8;

-- Both directions are required because a rewrite could add or drop rows.
SELECT 'Q2' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q2 EXCEPT ALL SELECT * FROM optimized_q2)
    UNION ALL
    (SELECT * FROM optimized_q2 EXCEPT ALL SELECT * FROM benchmark_q2)
) AS differences;
SELECT 'Q3' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q3 EXCEPT ALL SELECT * FROM optimized_q3)
    UNION ALL
    (SELECT * FROM optimized_q3 EXCEPT ALL SELECT * FROM benchmark_q3)
) AS differences;
SELECT 'Q8' AS query, count(*) AS differing_rows FROM (
    (SELECT * FROM benchmark_q8 EXCEPT ALL SELECT * FROM optimized_q8)
    UNION ALL
    (SELECT * FROM optimized_q8 EXCEPT ALL SELECT * FROM benchmark_q8)
) AS differences;
COMMIT;

-- Selective fraud reporting probe, separate from rule scoring.
-- Observed: Index Only Scan on 650 labeled rows, 437 result groups, zero
-- heap fetches, shared hit/read 1/4, and execution time 0.603 ms.
EXPLAIN (ANALYZE, BUFFERS)
SELECT cardholder_id, sum(amount)
FROM public.transactions
WHERE is_fraud = TRUE
GROUP BY cardholder_id;

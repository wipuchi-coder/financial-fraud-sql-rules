> 🌐 **Language / Idioma:** [🇪🇸 Español](README.md) | [🇺🇸 English](README.en.md)

# Rule-Based Financial Fraud & Anomaly Detection in SQL

A PostgreSQL 16 portfolio project inspired by the public [Credit Card Fraud Detection dataset](https://www.kaggle.com/datasets/mlg-ulb/creditcardfraud). It demonstrates how an investigation team can turn transaction sequences into review cues and evaluate the trade-off between detection and alert volume. The reproducible demo contains 150,000 synthetic transactions over 90 UTC days, generated with seed 42.

## Business problem and architecture

Rule engines need a clear event order, consistent context, and trustworthy evaluation labels. The pipeline loads data with psycopg COPY in one transaction, validates the relational keys, and builds a star schema for reporting. Staging cleans location text and adds UTC transaction hour, credit limit utilization, and home-to-merchant country context.

```mermaid
erDiagram
    dim_date ||..o{ fact_transactions : "dates"
    dim_cardholder ||..o{ fact_transactions : "makes"
    dim_merchant ||..o{ fact_transactions : "receives"

    dim_date {
        int date_key PK
        date full_date
        int year
        int month
        int day_of_week
        boolean is_weekend
    }
    dim_cardholder {
        varchar cardholder_id PK
        int account_age_days
        text tenure_tier
        text home_country
        text home_city
        varchar risk_segment
        numeric credit_limit
    }
    dim_merchant {
        varchar merchant_id PK
        text merchant_name
        text merchant_category
        text country
        text city
        boolean is_high_risk_mcc
    }
    fact_transactions {
        varchar transaction_id PK
        int date_key FK
        varchar cardholder_id FK
        varchar merchant_id FK
        timestamptz tx_timestamp
        int tx_hour
        varchar channel
        numeric amount
        numeric credit_utilization_pct
        boolean is_cross_border
        boolean is_fraud
        numeric fraud_amount
    }
```

The diagram shows logical keys for views. Physical constraints are defined in the [relational schema](docs/erd.en.md). Facts have transaction grain and use one reporting currency. Time-based rules break equal timestamps by transaction ID for reproducibility. The rolling amount rule uses at least five prior events and excludes the current amount; historical production validation would need an event ordering key and a time-based holdout. Fraud labels are evaluated after rule scoring. Merchant country is a proxy for location, and labeled fraud amount is gross exposure before recoveries.

## Reconciliation

| PostgreSQL control | Verified result |
| --- | ---: |
| Cardholders / merchants | 5,000 / 1,200 |
| Fact rows before and after all dimension joins | 150,000 / 150,000 |
| Missing dimensions / duplicate transactions | 0 / 0 |
| Gross value, staging and fact | USD 14,325,918.07 each |
| Labeled fraud value, staging and fact | USD 640,783.07 each |
| Labeled fraud transactions | 650 (0.4333%) |

The [load](sql/checks/02_mock_counts.sql) and [reconciliation](sql/checks/03_reconciliation.sql) checks raise an error if a control fails.

## Key findings

| Analysis | Observed result from the demo |
| --- | --- |
| Q1 · Velocity | 226 alerts with 100 labeled frauds. |
| Q2 · Amount | 5,116 alerts with 107 labeled frauds. |
| Q3 · Geography | 516 alerts with 150 labeled frauds. |
| Q4 · Channel and category | Online carried 650 frauds across 68,272 transactions, a 0.9521% rate. |
| Q5 · UTC hours | 04:00 UTC had the highest rate, 7.1882%, while 02:00 UTC had USD 178,973.37 in labeled fraud. |
| Q6 · Merchant ranking | Merchant M0431 ranked first by rate, with 3 frauds in 99 transactions (3.0303%). |
| Q7 · Loss concentration | 82 of 437 affected cardholders (18.76%) contributed 80.4752% of fraud value. |
| Q8 · Combined rules | 350 TP, 5,486 FP, 300 FN and 143,864 TN. **Precision 5.9973%, recall 53.8462%.** |

The synthetic fraud injections all use Online, so the channel result reflects the generator. Benign lookalikes and positive cases outside the designed signatures keep the rule evaluation from being a perfect match. These metrics describe the simulation, and production performance remains unmeasured. See the [measured examples](docs/insights_summary.en.md) and [eight queries](sql/04_business_queries.sql).

## SQL performance tuning

A baseline survey of the eight queries selected Q8, Q2 and Q3. The benchmark shows median execution time after a warm-up and three timed runs per phase on PostgreSQL 16.16. Scan types refer to the transaction table.

| Query | Baseline · Seq Scan | Indexes only · Index Only Scan | Rewrite + indexes · Index Only Scan | Reduction |
| --- | ---: | ---: | ---: | ---: |
| Q2 · Rolling z-score | 523.958 ms | 355.809 ms | 326.575 ms | 37.67% |
| Q3 · Country jumps | 416.109 ms | 299.684 ms | 165.071 ms | 60.33% |
| Q8 · Combined rules | 940.022 ms | 905.686 ms | 746.344 ms | 20.60% |

The chronological covering index supplies deterministic window order and eliminates temporary I/O in these plans. The rewrites remove joins that the rules do not need and reuse one memoized merchant lookup for geography. Q3 and Q8 trade more shared-cache hits for removal of the spilled sort; the main benchmark recorded zero shared blocks read on the warm cache. A separate fraud-only aggregation used the partial index. The [benchmark script](sql/05_performance.sql) records measured buffers and uses two-way `EXCEPT ALL` to compare results. It recreates only the two indexes it owns; run it on the local demo.

## Quickstart (3 commands)

Run from the repository root with Docker Compose v2, Python 3 and a fresh project volume. The shell instructions work on macOS, Linux and WSL.

```sh
docker compose up -d --wait
sh scripts/bootstrap.sh
docker compose exec -T db psql -X -U fraud -d fraud -v ON_ERROR_STOP=1 -f - < sql/04_business_queries.sql
```

Bootstrap creates a virtual environment, installs psycopg, applies the schema, loads the mock data and creates the views. PostgreSQL binds to `127.0.0.1:5435`. Export `POSTGRES_PORT` and `POSTGRES_PASSWORD` before startup if you change the defaults. `docker compose down` stops the service and preserves its named volume.

Run the controls and benchmark on the loaded demo:

```sh
for file in sql/checks/02_mock_counts.sql sql/checks/03_reconciliation.sql sql/05_performance.sql; do
  docker compose exec -T db psql -X -U fraud -d fraud -v ON_ERROR_STOP=1 -f - < "$file" || break
done
```

### CSV import

After applying the schema to a fresh database and installing `requirements.txt`, run `python scripts/load_data.py --csv`. Put `cardholders.csv`, `merchants.csv` and `transactions.csv` in `data/raw/` or pass `--raw-dir`. Use UTF-8 and the target column names as headers. Provide transactions and credit limits in one reporting currency and use timestamps with an explicit UTC offset. Apply staging and dimensional SQL after the import. For a separate database use `DATABASE_URL`.

The public anonymized file lacks the cardholder and merchant keys and location fields needed by these rules. CSV mode expects enriched extracts with those columns. The repository includes no raw financial data.

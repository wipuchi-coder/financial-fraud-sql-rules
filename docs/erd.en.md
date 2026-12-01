# Source relational model

```mermaid
erDiagram
    cardholders ||..o{ transactions : "makes"
    merchants ||..o{ transactions : "receives"
    cardholders {
        varchar cardholder_id PK
        int account_age_days
        char(2) home_country
        varchar home_city
        varchar risk_segment
        numeric credit_limit "numeric(12,2)"
    }
    merchants {
        varchar merchant_id PK
        varchar merchant_name
        varchar merchant_category
        char(2) country
        varchar city
        boolean is_high_risk_mcc
    }
    transactions {
        varchar transaction_id PK
        varchar cardholder_id FK
        varchar merchant_id FK
        timestamptz tx_timestamp
        numeric amount "numeric(12,2)"
        char(3) currency
        varchar channel
        boolean is_fraud
    }
```

Each transaction requires one cardholder and one merchant. A dimension record can exist without transactions.

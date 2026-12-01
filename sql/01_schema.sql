CREATE TABLE public.cardholders (
    cardholder_id varchar PRIMARY KEY,
    account_age_days int NOT NULL CHECK (account_age_days >= 0),
    home_country char(2) NOT NULL CHECK (home_country ~ '^[A-Za-z]{2}$'),
    home_city varchar NOT NULL,
    risk_segment varchar NOT NULL CHECK (risk_segment IN ('Low', 'Medium', 'High')),
    credit_limit numeric(12,2) NOT NULL CHECK (credit_limit > 0 AND credit_limit <> 'NaN'::numeric)
);
COMMENT ON TABLE public.cardholders IS 'One customer account and its reported home location.';
COMMENT ON COLUMN public.cardholders.cardholder_id IS 'Cardholder identifier.';
COMMENT ON COLUMN public.cardholders.account_age_days IS 'Account age in days at the source reference date.';
COMMENT ON COLUMN public.cardholders.home_country IS 'Two-letter country code for the cardholder home.';
COMMENT ON COLUMN public.cardholders.home_city IS 'Raw cardholder home city.';
COMMENT ON COLUMN public.cardholders.risk_segment IS 'Source risk segmentation.';
COMMENT ON COLUMN public.cardholders.credit_limit IS 'Credit limit in the reporting currency.';

CREATE TABLE public.merchants (
    merchant_id varchar PRIMARY KEY,
    merchant_name varchar NOT NULL,
    merchant_category varchar NOT NULL,
    country char(2) NOT NULL CHECK (country ~ '^[A-Za-z]{2}$'),
    city varchar NOT NULL,
    is_high_risk_mcc boolean NOT NULL DEFAULT FALSE
);
COMMENT ON TABLE public.merchants IS 'Merchant identity, location and source risk classification.';
COMMENT ON COLUMN public.merchants.merchant_id IS 'Merchant identifier.';
COMMENT ON COLUMN public.merchants.merchant_name IS 'Raw merchant display name.';
COMMENT ON COLUMN public.merchants.merchant_category IS 'Raw merchant category label.';
COMMENT ON COLUMN public.merchants.country IS 'Two-letter merchant country code.';
COMMENT ON COLUMN public.merchants.city IS 'Raw merchant city.';
COMMENT ON COLUMN public.merchants.is_high_risk_mcc IS 'Source merchant category risk indicator.';

CREATE TABLE public.transactions (
    transaction_id varchar PRIMARY KEY,
    cardholder_id varchar NOT NULL REFERENCES public.cardholders(cardholder_id),
    merchant_id varchar NOT NULL REFERENCES public.merchants(merchant_id),
    tx_timestamp timestamptz NOT NULL,
    amount numeric(12,2) NOT NULL CHECK (amount > 0 AND amount <> 'NaN'::numeric),
    currency char(3) NOT NULL DEFAULT 'USD' CHECK (currency ~ '^[A-Za-z]{3}$'),
    channel varchar NOT NULL CHECK (channel IN ('POS', 'Online', 'ATM', 'Contactless')),
    is_fraud boolean NOT NULL DEFAULT FALSE
);
COMMENT ON TABLE public.transactions IS 'One authorized transaction and its reference fraud label.';
COMMENT ON COLUMN public.transactions.transaction_id IS 'Transaction identifier and tie breaker for equal timestamps.';
COMMENT ON COLUMN public.transactions.cardholder_id IS 'Cardholder placing the transaction.';
COMMENT ON COLUMN public.transactions.merchant_id IS 'Merchant receiving the transaction.';
COMMENT ON COLUMN public.transactions.tx_timestamp IS 'Transaction time as an absolute instant.';
COMMENT ON COLUMN public.transactions.amount IS 'Transaction amount in the provided currency.';
COMMENT ON COLUMN public.transactions.currency IS 'Three-letter reporting currency code.';
COMMENT ON COLUMN public.transactions.channel IS 'Transaction channel.';
COMMENT ON COLUMN public.transactions.is_fraud IS 'Reference fraud label used only for evaluation and loss analysis.';

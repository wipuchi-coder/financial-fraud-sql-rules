"""Load normalized CSV extracts or a reproducible synthetic fraud benchmark."""

import argparse
import csv
import os
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path
from random import Random

import psycopg
from psycopg import sql

RAW = Path(__file__).resolve().parents[1] / "data" / "raw"
FIELDS = {
    "cardholders": "cardholder_id account_age_days home_country home_city risk_segment credit_limit".split(),
    "merchants": "merchant_id merchant_name merchant_category country city is_high_risk_mcc".split(),
    "transactions": "transaction_id cardholder_id merchant_id tx_timestamp amount currency channel is_fraud".split(),
}
LOCATIONS = (
    ("US", "Chicago"), ("CA", "Toronto"), ("GB", "London"), ("FR", "Paris"),
    ("BR", "São Paulo"), ("MX", "Mexico City"), ("DE", "Berlin"),
)
CATEGORIES = ("Groceries", "Restaurants", "Fuel", "Electronics", "Travel", "Digital Goods", "General Retail", "Cash")
CHANNELS = ("POS", "Online", "ATM", "Contactless")
START = datetime(2025, 1, 1, tzinfo=timezone.utc)
DAYS = 90
TX_COUNT = 150_000


def money(cents):
    return Decimal(cents).scaleb(-2)


def mock(seed):
    rng = Random(seed)
    cardholders, merchants, transactions = [], [], []
    merchant_ids_by_country = defaultdict(list)
    card_profile = []
    for i in range(5_000):
        name = f"C{i:05}"
        country, city = rng.choices(LOCATIONS, (49, 12, 10, 8, 9, 6, 6))[0]
        age = rng.randrange(20, 4201)
        risk = rng.choices(("Low", "Medium", "High"), (62, 30, 8))[0]
        limit_cents = rng.randrange(100_000, 950_001) if risk != "High" else rng.randrange(70_000, 420_001)
        typical_cents = rng.randrange(1_900, 16_001)
        city = f" {city.lower()} " if i % 9 == 0 else city
        cardholders.append((name, age, country, city, risk, money(limit_cents)))
        card_profile.append((name, country, limit_cents, typical_cents))
    for i in range(1_200):
        merchant_id = f"M{i:04}"
        country, city = LOCATIONS[i] if i < len(LOCATIONS) else rng.choices(LOCATIONS, (48, 12, 10, 8, 10, 6, 6))[0]
        category = rng.choice(CATEGORIES)
        risk = category in {"Digital Goods", "Cash"} and rng.random() < .65
        raw_category = f" {category.lower()} " if i % 5 == 0 else category
        raw_city = f" {city.upper()} " if i % 7 == 0 else city
        merchants.append((merchant_id, f" merchant {i:04} ", raw_category, country, raw_city, risk))
        merchant_ids_by_country[country].append(merchant_id)

    def choose_merchant(home, foreign=False):
        country = rng.choice([country for country in merchant_ids_by_country if country != home]) if foreign else home
        return rng.choice(merchant_ids_by_country[country])

    def append(card, second, cents, fraud=False, foreign=False, channel="Online"):
        customer_id, home, _, _ = card
        transactions.append((
            f"T{len(transactions):06}", customer_id, choose_merchant(home, foreign),
            START + timedelta(seconds=second), money(cents), "USD", channel, fraud,
        ))

    def time_in_period():
        return rng.randrange(10_800, DAYS * 86_400 - 10_800)

    def typical_amount(card):
        return max(150, min(card[2], int(card[3] * rng.lognormvariate(-0.24, 0.68))))

    # Include labeled cases and legitimate lookalikes for each major signal.
    for fraud, count in ((True, 100), (False, 125)):
        for card in rng.sample(card_profile, count):
            start = time_in_period()
            for offset in (0, 55, 130):
                append(card, start + offset, rng.randrange(80, 850) if fraud else typical_amount(card), fraud)
    for fraud, count in ((True, 150), (False, 190)):
        for card in rng.sample(card_profile, count):
            start = time_in_period()
            append(card, start, typical_amount(card), channel="POS")
            append(card, start + rng.randrange(400, 4_000), typical_amount(card), fraud, foreign=True)
    for fraud, count in ((True, 125), (False, 100)):
        for card in rng.sample(card_profile, count):
            night = rng.randrange(DAYS) * 86_400 + rng.randrange(3600, 5 * 3600)
            append(card, night, int(card[2] * rng.uniform(.87, .99)), fraud)
    for card in rng.sample(card_profile, 75):
        append(card, time_in_period(), typical_amount(card), True)
    for i in range(TX_COUNT - len(transactions)):
        card = card_profile[i] if i < len(card_profile) else rng.choice(card_profile)
        day = rng.randrange(DAYS)
        hour = rng.choices(range(24), [1 if hour < 6 else 5 if hour < 10 else 12 if hour < 22 else 4
                                       for hour in range(24)])[0]
        ts = day * 86_400 + hour * 3600 + rng.randrange(3600)
        channel = rng.choices(CHANNELS, (30, 45, 5, 20))[0]
        append(card, ts, typical_amount(card), foreign=rng.random() < .015, channel=channel)
    return dict(cardholders=cardholders, merchants=merchants, transactions=transactions)


def csv_rows(path, fields):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.DictReader(stream, strict=True)
        missing = set(fields) - set(reader.fieldnames or ())
        if missing:
            raise ValueError(f"{path.name}: missing columns {', '.join(sorted(missing))}")
        for row in reader:
            if None in row or any(row[column] is None for column in fields):
                raise ValueError(f"{path.name}:{reader.line_num}: malformed record")
            yield tuple(row[column].strip() for column in fields)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--mock", action="store_true", help="Generate the default synthetic dataset")
    mode.add_argument("--csv", action="store_true", help="Load three enriched CSV extracts")
    parser.add_argument("--raw-dir", type=Path, default=RAW)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    dsn = os.getenv("DATABASE_URL") or psycopg.conninfo.make_conninfo(
        host="127.0.0.1", port=os.getenv("POSTGRES_PORT", "5435"), dbname="fraud",
        user="fraud", password=os.getenv("POSTGRES_PASSWORD", "fraud_local"), connect_timeout=5,
    )
    sources = {table: csv_rows(args.raw_dir / f"{table}.csv", fields) for table, fields in FIELDS.items()} if args.csv else mock(args.seed)
    counts = {}
    try:
        with psycopg.connect(dsn) as connection, connection.cursor() as cursor:
            cursor.execute("SET LOCAL TIME ZONE 'UTC'")
            for table, fields in FIELDS.items():
                statement = sql.SQL("COPY {} ({}) FROM STDIN").format(
                    sql.Identifier("public", table), sql.SQL(", ").join(map(sql.Identifier, fields)))
                with cursor.copy(statement) as copy:
                    for row in sources[table]:
                        copy.write_row(row)
                counts[table] = cursor.rowcount
            cursor.execute("SELECT count(DISTINCT upper(trim(currency))) FROM public.transactions")
            if cursor.fetchone()[0] > 1:
                raise ValueError("Provide a single reporting currency for transactions and credit limits.")
    except (psycopg.Error, OSError, ValueError, csv.Error) as exc:
        parser.exit(1, f"Load failed and was rolled back: {exc}\n")
    for table, count in counts.items():
        print(f"{table}: {count:,}")


if __name__ == "__main__":
    main()

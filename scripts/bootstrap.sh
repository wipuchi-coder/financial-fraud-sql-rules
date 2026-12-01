#!/bin/sh
# Load a fresh PostgreSQL demo after starting Compose.
set -eu
cd "$(dirname "$0")/.."

python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt

apply_sql() {
    docker compose exec -T db psql -X -U fraud -d fraud \
        -v ON_ERROR_STOP=1 --single-transaction -f - < "$1"
}

apply_sql sql/01_schema.sql
.venv/bin/python scripts/load_data.py --mock
apply_sql sql/02_cleaning_views.sql
apply_sql sql/03_dimensional_model.sql

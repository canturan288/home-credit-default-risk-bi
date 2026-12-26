"""
Home Credit Default Risk — MySQL Staging Loader (hc_staging)

1. Loads MySQL credentials from .env
2. Infers clean MySQL types from data/sampled/*.csv and writes sql/staging/01_create_staging_tables.sql
3. Creates hc_staging schema and 5 staging tables
4. Bulk-loads all 5 CSVs via LOAD DATA LOCAL INFILE (empty strings -> NULL)
5. Applies sql/staging/02_create_indexes.sql
6. Reports expected CSV rows vs. loaded MySQL rows
"""

import os
import sys
import time
from pathlib import Path

import pandas as pd
import pymysql
from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parent.parent
SAMPLED_DIR = PROJECT_ROOT / "data" / "sampled"
STAGING_SQL_DIR = PROJECT_ROOT / "sql" / "staging"
DDL_PATH = STAGING_SQL_DIR / "01_create_staging_tables.sql"
INDEX_SQL_PATH = STAGING_SQL_DIR / "02_create_indexes.sql"

TABLES = [
    ("application_train", "application_train.csv"),
    ("installments_payments", "installments_payments.csv"),
    ("credit_card_balance", "credit_card_balance.csv"),
    ("bureau", "bureau.csv"),
    ("previous_application", "previous_application.csv"),
]

# Columns guaranteed to be integer keys/targets (NOT NULL for PKs)
NOT_NULL_COLS = {
    "application_train": {"SK_ID_CURR", "TARGET"},
    "installments_payments": {"SK_ID_PREV", "SK_ID_CURR"},
    "credit_card_balance": {"SK_ID_PREV", "SK_ID_CURR", "MONTHS_BALANCE"},
    "bureau": {"SK_ID_BUREAU", "SK_ID_CURR"},
    "previous_application": {"SK_ID_PREV", "SK_ID_CURR"},
}


def detect_line_ending(csv_path: Path) -> str:
    with open(csv_path, "rb") as f:
        line = f.readline()
    return r"\r\n" if line.endswith(b"\r\n") else r"\n"


def count_csv_rows(csv_path: Path) -> int:
    with open(csv_path, "rb") as f:
        # Subtract 1 for header row
        return sum(1 for _ in f) - 1


def infer_mysql_type(series: pd.Series, col_name: str, table_name: str) -> str:
    null_clause = "NOT NULL" if col_name in NOT_NULL_COLS.get(table_name, set()) else "NULL"
    dtype_str = str(series.dtype)

    if dtype_str.startswith("int"):
        return f"INT {null_clause}"
    if dtype_str.startswith("float"):
        return f"DOUBLE {null_clause}"

    # String / object column
    non_null = series.dropna().astype(str)
    max_len = int(non_null.str.len().max()) if not non_null.empty else 16
    varchar_len = max(32, min(255, ((max_len + 15) // 16) * 16 + 16))
    return f"VARCHAR({varchar_len}) {null_clause}"


def generate_ddl(db_name: str) -> tuple[str, dict[str, list[str]]]:
    statements = [
        "-- ============================================================================",
        f"-- Home Credit Default Risk — Staging Layer DDL ({db_name})",
        "-- Auto-generated from data/sampled/*.csv schemas for exact column alignment.",
        "-- ============================================================================",
        "",
        f"CREATE DATABASE IF NOT EXISTS `{db_name}`",
        "    CHARACTER SET utf8mb4",
        "    COLLATE utf8mb4_unicode_ci;",
        "",
        f"USE `{db_name}`;",
        "",
    ]
    table_columns: dict[str, list[str]] = {}

    for table_name, csv_name in TABLES:
        csv_path = SAMPLED_DIR / csv_name
        df_sample = pd.read_csv(csv_path, nrows=100_000, low_memory=False)
        cols = list(df_sample.columns)
        table_columns[table_name] = cols

        col_defs = []
        for col in cols:
            mysql_type = infer_mysql_type(df_sample[col], col, table_name)
            col_defs.append(f"    `{col}` {mysql_type}")

        statements.append(f"DROP TABLE IF EXISTS `{table_name}`;")
        statements.append(f"CREATE TABLE `{table_name}` (")
        statements.append(",\n".join(col_defs))
        statements.append(") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;")
        statements.append("")

    ddl_text = "\n".join(statements)
    STAGING_SQL_DIR.mkdir(parents=True, exist_ok=True)
    DDL_PATH.write_text(ddl_text, encoding="utf-8")
    return ddl_text, table_columns


def execute_sql_script(cursor, sql_text: str) -> None:
    # Remove single-line comments and split statements cleanly
    cleaned_lines = [
        line for line in sql_text.splitlines()
        if not line.strip().startswith("--")
    ]
    cleaned_sql = "\n".join(cleaned_lines)
    for stmt in cleaned_sql.split(";"):
        stmt = stmt.strip()
        if stmt:
            cursor.execute(stmt)


def load_csv_via_infile(cursor, table_name: str, csv_path: Path, columns: list[str]) -> None:
    line_ending = detect_line_ending(csv_path)
    posix_path = csv_path.resolve().as_posix()

    var_list = ", ".join(f"@c{i}" for i in range(len(columns)))
    set_list = ",\n        ".join(
        f"`{col}` = NULLIF(@c{i}, '')" for i, col in enumerate(columns)
    )

    sql = f"""
    LOAD DATA LOCAL INFILE '{posix_path}'
    INTO TABLE `{table_name}`
    CHARACTER SET utf8mb4
    FIELDS TERMINATED BY ','
    OPTIONALLY ENCLOSED BY '"'
    LINES TERMINATED BY '{line_ending}'
    IGNORE 1 LINES
    ({var_list})
    SET
        {set_list};
    """
    cursor.execute(sql)


def main() -> None:
    t0 = time.time()
    load_dotenv(PROJECT_ROOT / ".env")

    host = os.getenv("MYSQL_HOST", "localhost")
    port = int(os.getenv("MYSQL_PORT", "3306"))
    user = os.getenv("MYSQL_USER", "root")
    password = os.getenv("MYSQL_PASSWORD", "")
    db_name = os.getenv("MYSQL_STAGING_DB", "hc_staging")

    if not password or password == "your_password_here":
        print("HATA: .env dosyasında geçerli bir MYSQL_PASSWORD tanımlı değil.")
        sys.exit(1)

    print("[1/4] Staging DDL üretiliyor -> sql/staging/01_create_staging_tables.sql")
    ddl_text, table_columns = generate_ddl(db_name)

    print(f"[2/4] MySQL bağlantısı kuruluyor ({user}@{host}:{port}) ...")
    conn = pymysql.connect(
        host=host,
        port=port,
        user=user,
        password=password,
        local_infile=True,
        autocommit=False,
    )

    try:
        with conn.cursor() as cur:
            # Verify local_infile
            cur.execute("SHOW GLOBAL VARIABLES LIKE 'local_infile';")
            row = cur.fetchone()
            if not row or str(row[1]).upper() not in ("ON", "1"):
                print("HATA: MySQL sunucusunda local_infile KAPALI. 'SET PERSIST local_infile = 1;' çalıştırın.")
                sys.exit(1)

            print(f"[2/4] '{db_name}' şeması ve 5 tablo oluşturuluyor ...")
            execute_sql_script(cur, ddl_text)
            conn.commit()

            print("[3/4] CSV dosyaları LOAD DATA LOCAL INFILE ile yükleniyor ...")
            results = []
            for table_name, csv_name in TABLES:
                csv_path = SAMPLED_DIR / csv_name
                expected_rows = count_csv_rows(csv_path)
                t_tbl = time.time()
                load_csv_via_infile(cur, table_name, csv_path, table_columns[table_name])
                conn.commit()

                cur.execute(f"SELECT COUNT(*) FROM `{table_name}`;")
                loaded_rows = int(cur.fetchone()[0])
                dt = time.time() - t_tbl
                results.append((table_name, expected_rows, loaded_rows, dt))
                print(f"  - {table_name:<24} {loaded_rows:>10,} / {expected_rows:>10,} satır ({dt:.1f} sn)")

            print("[4/4] İndeksler oluşturuluyor (sql/staging/02_create_indexes.sql) ...")
            t_idx = time.time()
            index_sql = INDEX_SQL_PATH.read_text(encoding="utf-8")
            execute_sql_script(cur, index_sql)
            conn.commit()
            print(f"  - İndeksleme tamamlandı ({time.time() - t_idx:.1f} sn)")

    finally:
        conn.close()

    total_expected = sum(r[1] for r in results)
    total_loaded = sum(r[2] for r in results)
    all_match = all(r[1] == r[2] for r in results)

    print("\n" + "=" * 78)
    print(f"MYSQL STAGING YÜKLEME RAPORU ({db_name})")
    print("=" * 78)
    print(f"{'Tablo':<26} {'Beklenen (CSV)':>15} {'Yüklenen (MySQL)':>17} {'Durum':>10} {'Süre':>7}")
    print("-" * 78)
    for tbl, exp, lod, dt in results:
        status = "OK" if exp == lod else "FARK!"
        print(f"{tbl:<26} {exp:>15,} {lod:>17,} {status:>10} {dt:>6.1f}s")
    print("-" * 78)
    print(
        f"{'TOPLAM':<26} {total_expected:>15,} {total_loaded:>17,} "
        f"{'OK' if all_match else 'HATA!':>10} {time.time() - t0:>6.1f}s"
    )
    print("=" * 78)


if __name__ == "__main__":
    main()

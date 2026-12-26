"""
Home Credit Default Risk — Build hc_gold Star Schema & Export for Power BI

1. Executes sql/gold/01_create_gold_schema.sql
2. Executes sql/gold/02_populate_gold_tables.sql
3. Verifies row counts, referential integrity (0 orphans), and risk_segment summary
4. Exports all 7 Gold Star Schema tables to data/gold/*.csv for Power BI Desktop
"""

import os
import sys
import time
from pathlib import Path

import pandas as pd
import pymysql
from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parent.parent
GOLD_SQL_DIR = PROJECT_ROOT / "sql" / "gold"
GOLD_EXPORT_DIR = PROJECT_ROOT / "data" / "gold"

DDL_SQL = GOLD_SQL_DIR / "01_create_gold_schema.sql"
POPULATE_SQL = GOLD_SQL_DIR / "02_populate_gold_tables.sql"

GOLD_TABLES = [
    "dim_date",
    "dim_credit_type",
    "dim_dpd_bucket",
    "dim_customer",
    "fact_applications",
    "fact_installments_monthly",
    "fact_cc_rollrate",
]


def split_sql_statements(sql_text: str) -> list[str]:
    cleaned_lines = [
        line for line in sql_text.splitlines()
        if not line.strip().startswith("--")
    ]
    cleaned = "\n".join(cleaned_lines)
    return [stmt.strip() for stmt in cleaned.split(";") if stmt.strip()]


def main() -> None:
    t0 = time.time()
    load_dotenv(PROJECT_ROOT / ".env")

    host = os.getenv("MYSQL_HOST", "localhost")
    port = int(os.getenv("MYSQL_PORT", "3306"))
    user = os.getenv("MYSQL_USER", "root")
    password = os.getenv("MYSQL_PASSWORD", "")
    gold_db = os.getenv("MYSQL_GOLD_DB", "hc_gold")

    if not password:
        print("HATA: .env içinde MYSQL_PASSWORD bulunamadı.")
        sys.exit(1)

    conn = pymysql.connect(
        host=host,
        port=port,
        user=user,
        password=password,
        autocommit=False,
    )

    try:
        with conn.cursor() as cur:
            print("[1/4] hc_gold DDL çalıştırılıyor (01_create_gold_schema.sql) ...")
            for stmt in split_sql_statements(DDL_SQL.read_text(encoding="utf-8")):
                cur.execute(stmt)
            conn.commit()

            print("[2/4] hc_gold Star Schema tabloları dolduruluyor (02_populate_gold_tables.sql) ...")
            stmts = split_sql_statements(POPULATE_SQL.read_text(encoding="utf-8"))
            for idx, stmt in enumerate(stmts, start=1):
                ts = time.time()
                cur.execute(stmt)
                conn.commit()
                if stmt.upper().startswith("INSERT INTO"):
                    tbl = stmt.split()[2]
                    print(f"  - {tbl:<28} ({time.time() - ts:.1f} sn)")

            print("[3/4] Satır sayıları ve referans bütünlüğü (0 orphan) doğrulanıyor ...")
            cur.execute(f"USE `{gold_db}`;")

            counts = []
            for tbl in GOLD_TABLES:
                cur.execute(f"SELECT COUNT(*) FROM `{tbl}`;")
                counts.append((tbl, int(cur.fetchone()[0])))

            # FK orphan checks
            orphan_checks = [
                ("fact_applications -> dim_customer",
                 "SELECT COUNT(*) FROM fact_applications f LEFT JOIN dim_customer d ON f.sk_id_curr = d.sk_id_curr WHERE d.sk_id_curr IS NULL"),
                ("fact_applications -> dim_credit_type",
                 "SELECT COUNT(*) FROM fact_applications f LEFT JOIN dim_credit_type d ON f.credit_type_id = d.credit_type_id WHERE d.credit_type_id IS NULL"),
                ("fact_installments_monthly -> dim_customer",
                 "SELECT COUNT(*) FROM fact_installments_monthly f LEFT JOIN dim_customer d ON f.sk_id_curr = d.sk_id_curr WHERE d.sk_id_curr IS NULL"),
                ("fact_installments_monthly -> dim_date",
                 "SELECT COUNT(*) FROM fact_installments_monthly f LEFT JOIN dim_date d ON f.due_month_key = d.date_key WHERE d.date_key IS NULL"),
                ("fact_installments_monthly -> dim_dpd_bucket",
                 "SELECT COUNT(*) FROM fact_installments_monthly f LEFT JOIN dim_dpd_bucket d ON f.dpd_bucket_id = d.dpd_bucket_id WHERE d.dpd_bucket_id IS NULL"),
                ("fact_cc_rollrate -> dim_customer",
                 "SELECT COUNT(*) FROM fact_cc_rollrate f LEFT JOIN dim_customer d ON f.sk_id_curr = d.sk_id_curr WHERE d.sk_id_curr IS NULL"),
                ("fact_cc_rollrate -> dim_date",
                 "SELECT COUNT(*) FROM fact_cc_rollrate f LEFT JOIN dim_date d ON f.month_date_key = d.date_key WHERE d.date_key IS NULL"),
                ("fact_cc_rollrate -> dim_dpd_bucket",
                 "SELECT COUNT(*) FROM fact_cc_rollrate f LEFT JOIN dim_dpd_bucket d ON f.curr_dpd_bucket_id = d.dpd_bucket_id WHERE d.dpd_bucket_id IS NULL"),
            ]
            orphan_results = []
            for label, q in orphan_checks:
                cur.execute(q)
                orphan_results.append((label, int(cur.fetchone()[0])))

            # Composite Risk Segment preview
            cur.execute("""
                SELECT
                    risk_segment,
                    COUNT(*) AS musteri_adedi,
                    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pay_yuzde,
                    SUM(target) AS temerrut_adedi,
                    ROUND(AVG(target) * 100, 2) AS temerrut_orani_yuzde
                FROM fact_applications
                GROUP BY risk_segment, risk_segment_sort
                ORDER BY risk_segment_sort;
            """)
            risk_seg_rows = cur.fetchall()

        print("[4/4] Power BI için data/gold/*.csv dışa aktarılıyor ...")
        GOLD_EXPORT_DIR.mkdir(parents=True, exist_ok=True)
        export_sizes = []
        for tbl in GOLD_TABLES:
            out_path = GOLD_EXPORT_DIR / f"{tbl}.csv"
            te = time.time()
            # Chunked read for large fact tables
            first = True
            with conn.cursor() as cur_exp:
                cur_exp.execute(f"SELECT * FROM `{gold_db}`.`{tbl}`;")
                col_names = [desc[0] for desc in cur_exp.description]
                while True:
                    rows = cur_exp.fetchmany(100_000)
                    if not rows:
                        break
                    df = pd.DataFrame(rows, columns=col_names)
                    df.to_csv(out_path, mode="w" if first else "a", header=first, index=False)
                    first = False
            size_mb = out_path.stat().st_size / (1024 * 1024)
            export_sizes.append((tbl, size_mb, time.time() - te))

    finally:
        conn.close()

    print("\n" + "=" * 78)
    print(f"HC_GOLD STAR SCHEMA & POWER BI EXPORT RAPORU ({time.time() - t0:.1f} sn)")
    print("=" * 78)
    print(f"{'Tablo':<30} {'Satır Sayısı':>14} {'CSV Boyut (MB)':>16}")
    print("-" * 78)
    size_map = {t: s for t, s, _ in export_sizes}
    for tbl, cnt in counts:
        print(f"{tbl:<30} {cnt:>14,} {size_map[tbl]:>15.2f}")
    print("=" * 78)

    print("\nREFERANS BÜTÜNLÜĞÜ (FK ORPHAN KONTROLÜ):")
    total_orphans = 0
    for label, orph in orphan_results:
        total_orphans += orph
        print(f"  - {label:<46} Orphan: {orph}")
    print(f"  => SONUÇ: {'BAŞARILI (0 orphan)' if total_orphans == 0 else 'HATA!'}")

    print("\nKOMPOZİT RİSK SEGMENTİ ÖZETİ (fact_applications):")
    print(f"{'Risk Segmenti':<16} {'Müşteri':>10} {'Pay %':>8} {'Temerrüt':>10} {'Oran %':>8}")
    print("-" * 56)
    for r in risk_seg_rows:
        print(f"{r[0]:<16} {r[1]:>10,} {float(r[2]):>7.2f}% {int(r[3]):>10,} {float(r[4]):>7.2f}%")


if __name__ == "__main__":
    main()

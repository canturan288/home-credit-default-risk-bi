"""
Home Credit Default Risk — Stratified Sampling Script

Selects a stratified sample of 60,000 SK_ID_CURR from application_train.csv
preserving the TARGET (0/1) distribution (random_state=42), then filters the
other 4 core relational tables to keep 100% referential integrity (0 orphans).
"""

from pathlib import Path
import sys
import time
import pandas as pd

PROJECT_ROOT = Path(__file__).resolve().parent.parent
RAW_DIR = PROJECT_ROOT / "data" / "raw"
SAMPLED_DIR = PROJECT_ROOT / "data" / "sampled"

SAMPLE_SIZE = 60_000
RANDOM_STATE = 42
CHUNK_SIZE = 500_000

CORE_FILES = [
    "application_train.csv",
    "installments_payments.csv",
    "credit_card_balance.csv",
    "bureau.csv",
    "previous_application.csv",
]

CHILD_FILES = [
    "installments_payments.csv",
    "credit_card_balance.csv",
    "bureau.csv",
    "previous_application.csv",
]


def check_required_files() -> None:
    missing = [f for f in CORE_FILES if not (RAW_DIR / f).exists()]
    if missing:
        print("HATA: data/raw/ klasöründe eksik dosyalar var:")
        for f in missing:
            print(f"  - {f}")
        sys.exit(1)


def sample_application_train() -> tuple[set[int], dict]:
    src = RAW_DIR / "application_train.csv"
    dst = SAMPLED_DIR / "application_train.csv"

    print(f"[1/5] Okunuyor: {src.name} ...")
    df = pd.read_csv(src, low_memory=False)

    raw_rows = len(df)
    raw_pos = int((df["TARGET"] == 1).sum())
    raw_rate = raw_pos / raw_rows

    n_pos = round(SAMPLE_SIZE * raw_rate)
    n_neg = SAMPLE_SIZE - n_pos

    df_pos = df[df["TARGET"] == 1].sample(n=n_pos, random_state=RANDOM_STATE)
    df_neg = df[df["TARGET"] == 0].sample(n=n_neg, random_state=RANDOM_STATE)

    sampled = (
        pd.concat([df_pos, df_neg], ignore_index=True)
        .sample(frac=1.0, random_state=RANDOM_STATE)
        .reset_index(drop=True)
    )

    sampled.to_csv(dst, index=False)

    sampled_ids = set(sampled["SK_ID_CURR"].astype(int).tolist())
    sampled_pos = int((sampled["TARGET"] == 1).sum())
    sampled_rate = sampled_pos / len(sampled)

    stats = {
        "file": "application_train.csv",
        "raw_rows": raw_rows,
        "sampled_rows": len(sampled),
        "unique_customers": len(sampled_ids),
        "orphans": 0,
        "raw_pos": raw_pos,
        "raw_rate": raw_rate,
        "sampled_pos": sampled_pos,
        "sampled_rate": sampled_rate,
    }
    return sampled_ids, stats


def filter_child_table(filename: str, sampled_ids: set[int], step_idx: int) -> dict:
    src = RAW_DIR / filename
    dst = SAMPLED_DIR / filename

    print(f"[{step_idx}/5] Filtreleniyor (chunked): {filename} ...")
    raw_rows = 0
    sampled_rows = 0
    matched_ids: set[int] = set()
    first_chunk = True

    for chunk in pd.read_csv(src, chunksize=CHUNK_SIZE, low_memory=False):
        raw_rows += len(chunk)
        filtered = chunk[chunk["SK_ID_CURR"].isin(sampled_ids)]
        if not filtered.empty:
            sampled_rows += len(filtered)
            matched_ids.update(filtered["SK_ID_CURR"].astype(int).unique().tolist())
            filtered.to_csv(
                dst,
                mode="w" if first_chunk else "a",
                header=first_chunk,
                index=False,
            )
            first_chunk = False

    orphans = len(matched_ids - sampled_ids)
    return {
        "file": filename,
        "raw_rows": raw_rows,
        "sampled_rows": sampled_rows,
        "unique_customers": len(matched_ids),
        "orphans": orphans,
    }


def main() -> None:
    t0 = time.time()
    SAMPLED_DIR.mkdir(parents=True, exist_ok=True)
    check_required_files()

    sampled_ids, app_stats = sample_application_train()
    all_stats = [app_stats]

    for idx, fname in enumerate(CHILD_FILES, start=2):
        all_stats.append(filter_child_table(fname, sampled_ids, idx))

    elapsed = time.time() - t0
    print("\n" + "=" * 86)
    print("ÖRNEKLEME VE REFERANS BÜTÜNLÜĞÜ RAPORU")
    print("=" * 86)
    print(
        f"{'Tablo':<28} {'Ham Satır':>12} {'Örneklem':>12} {'Oran':>8} "
        f"{'Tekil Müşteri':>14} {'Orphan':>8}"
    )
    print("-" * 86)

    total_raw = 0
    total_sampled = 0
    total_orphans = 0
    for s in all_stats:
        ratio = (s["sampled_rows"] / s["raw_rows"] * 100) if s["raw_rows"] else 0.0
        total_raw += s["raw_rows"]
        total_sampled += s["sampled_rows"]
        total_orphans += s["orphans"]
        print(
            f"{s['file']:<28} {s['raw_rows']:>12,} {s['sampled_rows']:>12,} "
            f"{ratio:>7.2f}% {s['unique_customers']:>14,} {s['orphans']:>8}"
        )

    print("-" * 86)
    total_ratio = (total_sampled / total_raw * 100) if total_raw else 0.0
    print(
        f"{'TOPLAM':<28} {total_raw:>12,} {total_sampled:>12,} "
        f"{total_ratio:>7.2f}% {'-':>14} {total_orphans:>8}"
    )
    print("=" * 86)

    print("\nTARGET (Temerrüt) Oranı Koruması:")
    print(
        f"  Ham Veri     : {app_stats['raw_pos']:,} / {app_stats['raw_rows']:,} "
        f"({app_stats['raw_rate'] * 100:.4f}%)"
    )
    print(
        f"  Örneklem Veri: {app_stats['sampled_pos']:,} / {app_stats['sampled_rows']:,} "
        f"({app_stats['sampled_rate'] * 100:.4f}%)"
    )
    print(
        f"  Referans Bütünlüğü: {'BAŞARILI (0 orphan)' if total_orphans == 0 else 'HATA!'}"
    )
    print(f"  Süre: {elapsed:.1f} sn")


if __name__ == "__main__":
    main()

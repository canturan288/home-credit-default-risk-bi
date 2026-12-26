"""
Home Credit Default Risk — Statistical Validation Step S2
Non-Parametric Continuous Tests: Mann-Whitney U (+ Rank-Biserial r) & 2-Sample KS

Inputs : data/gold/fact_applications.csv, data/gold/dim_customer.csv
Outputs: docs/statistical_validation/s2_continuous_ks_mwu.csv
"""

from pathlib import Path
import numpy as np
import pandas as pd
from scipy.stats import ks_2samp, mannwhitneyu

PROJECT_ROOT = Path(__file__).resolve().parent.parent
GOLD_DIR = PROJECT_ROOT / "data" / "gold"
OUT_DIR = PROJECT_ROOT / "docs" / "statistical_validation"

CONTINUOUS_FEATURES = [
    "ext_source_2",
    "ext_source_3",
    "age_years",
    "avg_cc_utilization",
    "prev_refusal_rate",
    "bureau_debt_to_income",
    "credit_to_income",
    "max_dpd",
]


def calc_iqr(series: pd.Series) -> float:
    q75, q25 = np.percentile(series, [75, 25])
    return float(q75 - q25)


def interpret_ks(ks_val: float) -> str:
    if ks_val < 0.05:
        return "Cok Zayif (<0.05)"
    if ks_val < 0.15:
        return "Zayif (0.05-0.15)"
    if ks_val < 0.25:
        return "Orta (0.15-0.25)"
    return "Guclu (0.25+)"


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    fact = pd.read_csv(GOLD_DIR / "fact_applications.csv")
    dim_cust = pd.read_csv(GOLD_DIR / "dim_customer.csv")
    df = fact.merge(dim_cust, on="sk_id_curr", how="inner")

    n_total = len(df)
    assert n_total == 60_000, f"Beklenen 60,000 satir, bulunan: {n_total}"

    rows = []
    for col in CONTINUOUS_FEATURES:
        valid = df[[col, "target"]].dropna()
        n_valid = len(valid)
        missing_pct = (1.0 - n_valid / n_total) * 100.0

        g0 = valid.loc[valid["target"] == 0, col]
        g1 = valid.loc[valid["target"] == 1, col]
        n0, n1 = len(g0), len(g1)

        # Mann-Whitney U (g1 = TARGET=1 vs g0 = TARGET=0)
        u_stat, mwu_p = mannwhitneyu(g1, g0, alternative="two-sided")
        # Rank-Biserial r: >0 means TARGET=1 tends to be higher; <0 means TARGET=1 tends to be lower
        rank_biserial_r = (2.0 * float(u_stat)) / (n1 * n0) - 1.0

        # 2-Sample Kolmogorov-Smirnov test
        ks_res = ks_2samp(g1, g0)
        ks_stat = float(ks_res.statistic)
        ks_p = float(ks_res.pvalue)

        rows.append(
            {
                "degisken": col,
                "n_valid": n_valid,
                "eksik_yuzde": round(missing_pct, 2),
                "medyan_t0": round(float(g0.median()), 4),
                "iqr_t0": round(calc_iqr(g0), 4),
                "medyan_t1": round(float(g1.median()), 4),
                "iqr_t1": round(calc_iqr(g1), 4),
                "mwu_u": round(float(u_stat), 1),
                "mwu_p": float(mwu_p),
                "rank_biserial_r": round(rank_biserial_r, 4),
                "ks_stat": round(ks_stat, 4),
                "ks_p": float(ks_p),
                "ks_yorum": interpret_ks(ks_stat),
            }
        )

    res_df = pd.DataFrame(rows).sort_values("ks_stat", ascending=False).reset_index(drop=True)
    res_df.to_csv(OUT_DIR / "s2_continuous_ks_mwu.csv", index=False)

    print("=" * 124)
    print("ADIM S2: SUREKLI DEGISKENLER — MANN-WHITNEY U (+ RANK-BISERIAL r) & 2-SAMPLE KS (KS'YE GORE SIRALI)")
    print("Rank-Biserial r Yonu: (+) -> Temerrut (TARGET=1) grubu daha YUKSEK | (-) -> Temerrut grubu daha DUSUK")
    print("=" * 124)
    print(
        f"{'Degisken':<22} {'N_valid':>8} {'Eksik%':>7} "
        f"{'Med(T0)':>9} {'IQR(T0)':>9} {'Med(T1)':>9} {'IQR(T1)':>9} "
        f"{'r_rb':>8} {'MWU_p':>10} {'KS':>7} {'KS_p':>10} {'KS Yorum':<16}"
    )
    print("-" * 124)
    for _, r in res_df.iterrows():
        mwu_p_str = "<1e-16" if r["mwu_p"] < 1e-16 else f"{r['mwu_p']:.2e}"
        ks_p_str = "<1e-16" if r["ks_p"] < 1e-16 else f"{r['ks_p']:.2e}"
        print(
            f"{r['degisken']:<22} {int(r['n_valid']):>8,} {r['eksik_yuzde']:>6.2f}% "
            f"{r['medyan_t0']:>9.4f} {r['iqr_t0']:>9.4f} {r['medyan_t1']:>9.4f} {r['iqr_t1']:>9.4f} "
            f"{r['rank_biserial_r']:>+8.4f} {mwu_p_str:>10} {r['ks_stat']:>7.4f} {ks_p_str:>10} {r['ks_yorum']:<16}"
        )
    print("=" * 124)


if __name__ == "__main__":
    main()

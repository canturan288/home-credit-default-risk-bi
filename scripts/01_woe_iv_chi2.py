"""
Home Credit Default Risk — Statistical Validation Step S1
Weight of Evidence (WoE), Information Value (IV), Chi-Square & Cramer's V

Inputs : data/gold/fact_applications.csv, data/gold/dim_customer.csv
Outputs: docs/statistical_validation/s1_iv_chi2_summary.csv
         docs/statistical_validation/s1_woe_details.csv
"""

from pathlib import Path
import numpy as np
import pandas as pd
from scipy.stats import chi2_contingency

PROJECT_ROOT = Path(__file__).resolve().parent.parent
GOLD_DIR = PROJECT_ROOT / "data" / "gold"
OUT_DIR = PROJECT_ROOT / "docs" / "statistical_validation"

# (column_name, optional_sort_column, is_composite_benchmark)
FEATURES = [
    ("age_band", "age_band_sort", False),
    ("employment_band", "employment_band_sort", False),
    ("name_education_type", None, False),
    ("code_gender", None, False),
    ("name_income_type", None, False),
    ("dpd_bucket_label", "dpd_bucket_sort", False),
    ("late_streak_band", "late_streak_sort", False),
    ("cc_util_band", "cc_util_sort", False),
    ("bureau_debt_band", "bureau_debt_sort", False),
    ("prev_refusal_band", "prev_refusal_sort", False),
    ("risk_segment", "risk_segment_sort", True),
]


def interpret_iv(iv: float) -> str:
    if iv < 0.02:
        return "Etkisiz (<0.02)"
    if iv < 0.10:
        return "Zayif (0.02-0.10)"
    if iv < 0.30:
        return "Orta (0.10-0.30)"
    if iv <= 0.50:
        return "Guclu (0.30-0.50)"
    return "Cok Guclu / Supheli (>0.50)"


def compute_woe_iv_chi2(
    df: pd.DataFrame, col: str, sort_col: str | None = None
) -> tuple[dict, pd.DataFrame]:
    work = df[[col, "target"] + ([sort_col] if sort_col else [])].copy()
    work[col] = work[col].fillna("Bilinmiyor").astype(str)

    # Contingency counts per category
    grp = (
        work.groupby(col, observed=False)
        .agg(
            musteri_adedi=("target", "count"),
            bad_cnt=("target", "sum"),
        )
        .reset_index()
    )
    grp["good_cnt"] = grp["musteri_adedi"] - grp["bad_cnt"]

    if sort_col:
        order_map = work.groupby(col, observed=False)[sort_col].min()
        grp["_sort"] = grp[col].map(order_map)
        grp = grp.sort_values("_sort").drop(columns="_sort").reset_index(drop=True)
    else:
        grp = grp.sort_values("musteri_adedi", ascending=False).reset_index(drop=True)

    # Chi-Square & Cramer's V on raw contingency table
    contingency = grp[["good_cnt", "bad_cnt"]].to_numpy()
    chi2_stat, p_value, dof, _ = chi2_contingency(contingency)
    n_total = contingency.sum()
    min_dim = min(contingency.shape) - 1
    cramers_v = float(np.sqrt(chi2_stat / (n_total * min_dim))) if min_dim > 0 else 0.0

    # WoE & IV (apply 0.5 Laplace smoothing only if any cell is 0)
    needs_smooth = (grp["good_cnt"] == 0).any() or (grp["bad_cnt"] == 0).any()
    eps = 0.5 if needs_smooth else 0.0

    good_adj = grp["good_cnt"] + eps
    bad_adj = grp["bad_cnt"] + eps

    dist_good = good_adj / good_adj.sum()
    dist_bad = bad_adj / bad_adj.sum()

    # Convention: WoE = ln(%Good / %Bad) -> Positive = Safer, Negative = Riskier
    grp["portfoy_payi_yuzde"] = (grp["musteri_adedi"] / n_total * 100).round(2)
    grp["temerrut_orani_yuzde"] = (grp["bad_cnt"] / grp["musteri_adedi"] * 100).round(2)
    grp["woe"] = np.log(dist_good / dist_bad).round(4)
    grp["iv_katkisi"] = ((dist_good - dist_bad) * np.log(dist_good / dist_bad)).round(4)

    total_iv = float(((dist_good - dist_bad) * np.log(dist_good / dist_bad)).sum())

    detail_df = grp.rename(columns={col: "kategori"}).copy()
    detail_df.insert(0, "degisken", col)

    summary = {
        "degisken": col,
        "kategori_sayisi": len(grp),
        "IV": round(total_iv, 4),
        "IV_yorum": interpret_iv(total_iv),
        "chi2_stat": round(float(chi2_stat), 2),
        "dof": int(dof),
        "p_value": float(p_value),
        "cramers_v": round(cramers_v, 4),
    }
    return summary, detail_df


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    fact = pd.read_csv(GOLD_DIR / "fact_applications.csv")
    dim_cust = pd.read_csv(GOLD_DIR / "dim_customer.csv")
    df = fact.merge(dim_cust, on="sk_id_curr", how="inner")

    assert len(df) == 60_000, f"Beklenen 60,000 satir, bulunan: {len(df)}"

    summaries = []
    details = []
    for col, sort_col, is_bench in FEATURES:
        s, d = compute_woe_iv_chi2(df, col, sort_col)
        s["tip"] = "Kompozit Referans" if is_bench else "Tekil Degisken"
        summaries.append(s)
        details.append(d)

    summary_df = (
        pd.DataFrame(summaries)
        .sort_values(["tip", "IV"], ascending=[False, False])
        .reset_index(drop=True)
    )
    details_df = pd.concat(details, ignore_index=True)

    summary_df.to_csv(OUT_DIR / "s1_iv_chi2_summary.csv", index=False)
    details_df.to_csv(OUT_DIR / "s1_woe_details.csv", index=False)

    print("=" * 100)
    print("ADIM S1: KATEGORIK RISK AYRISTIRMA GUCU (IV, KI-KARE & CRAMER'S V) — N = 60,000")
    print("=" * 100)
    print(
        f"{'Degisken':<24} {'Tip':<18} {'Kat':>3} {'IV':>8} "
        f"{'IV Yorum':<20} {'Chi2':>9} {'p-val':>10} {'Cramer V':>9}"
    )
    print("-" * 100)
    for _, r in summary_df.iterrows():
        p_str = "<1e-16" if r["p_value"] < 1e-16 else f"{r['p_value']:.2e}"
        print(
            f"{r['degisken']:<24} {r['tip']:<18} {r['kategori_sayisi']:>3} "
            f"{r['IV']:>8.4f} {r['IV_yorum']:<20} {r['chi2_stat']:>9.2f} "
            f"{p_str:>10} {r['cramers_v']:>9.4f}"
        )
    print("=" * 100)

    # Top 5 individual features by IV
    top5 = (
        summary_df[summary_df["tip"] == "Tekil Degisken"]
        .head(5)["degisken"]
        .tolist()
    )
    print("\nEN YUKSEK IV'LI ILK 5 TEKIL DEGISKEN — DETAY WoE TABLOLARI")
    print("(Konvansiyon: WoE = ln(%Good / %Bad) -> Pozitif: Daha Guvenli, Negatif: Daha Riskli)")
    for feat in top5:
        sub = details_df[details_df["degisken"] == feat]
        iv_val = summary_df.loc[summary_df["degisken"] == feat, "IV"].values[0]
        print(f"\n--- {feat} (Toplam IV = {iv_val:.4f}) ---")
        print(
            f"{'Kategori':<34} {'Musteri':>8} {'Pay%':>7} {'Temerrut':>9} "
            f"{'Oran%':>7} {'WoE':>8} {'IV Katki':>9}"
        )
        print("-" * 86)
        for _, r in sub.iterrows():
            print(
                f"{r['kategori']:<34} {int(r['musteri_adedi']):>8,} "
                f"{r['portfoy_payi_yuzde']:>6.2f}% {int(r['bad_cnt']):>9,} "
                f"{r['temerrut_orani_yuzde']:>6.2f}% {r['woe']:>8.4f} {r['iv_katkisi']:>9.4f}"
            )


if __name__ == "__main__":
    main()

"""
Home Credit Default Risk — Statistical Validation Step S3
2D Risk Segmentation Matrices & Credit Policy Decision Zones

Matrices:
  1. employment_band x prev_refusal_band (N = 60,000)
  2. ext_source_2 quartiles (Q1-Q4 + Eksik) x prev_refusal_band (N = 60,000)

Policy Thresholds (Portfolio baseline default rate = 8.07%):
  - Otomatik Onay    : Default Rate < 6.0%
  - Manuel Inceleme  : 6.0% <= Default Rate < 12.0%
  - Yuksek Risk / Ret: Default Rate >= 12.0%

Outputs -> docs/statistical_validation/:
  - s3_matrix1_employment_x_refusal.csv
  - s3_matrix2_ext2_x_refusal.csv
  - s3_policy_zone_summary.csv
"""

from pathlib import Path
import pandas as pd

PROJECT_ROOT = Path(__file__).resolve().parent.parent
GOLD_DIR = PROJECT_ROOT / "data" / "gold"
OUT_DIR = PROJECT_ROOT / "docs" / "statistical_validation"

AUTO_APPROVE_MAX = 6.0
HIGH_RISK_MIN = 12.0


def classify_policy_zone(default_rate_pct: float) -> str:
    if default_rate_pct < AUTO_APPROVE_MAX:
        return "Otomatik Onay (<6%)"
    if default_rate_pct < HIGH_RISK_MIN:
        return "Manuel Inceleme (6-12%)"
    return "Yuksek Risk / Ret (12%+)"


def build_2d_matrix(
    df: pd.DataFrame,
    row_col: str,
    row_sort_col: str,
    col_col: str,
    col_sort_col: str,
    matrix_name: str,
) -> tuple[pd.DataFrame, pd.DataFrame]:
    n_total = len(df)
    bad_total = int(df["target"].sum())

    grp = (
        df.groupby([row_col, row_sort_col, col_col, col_sort_col], observed=False)
        .agg(
            musteri_adedi=("target", "count"),
            temerrut_adedi=("target", "sum"),
        )
        .reset_index()
        .sort_values([row_sort_col, col_sort_col])
        .reset_index(drop=True)
    )

    grp["portfoy_payi_yuzde"] = (grp["musteri_adedi"] / n_total * 100).round(2)
    grp["temerrut_orani_yuzde"] = (grp["temerrut_adedi"] / grp["musteri_adedi"] * 100).round(2)
    grp["karar_bolgesi"] = grp["temerrut_orani_yuzde"].apply(classify_policy_zone)
    grp["dusuk_orneklem_uyari"] = grp["musteri_adedi"].apply(lambda n: "Evet (n<30)" if n < 30 else "Hayir")

    zone_order = {
        "Otomatik Onay (<6%)": 1,
        "Manuel Inceleme (6-12%)": 2,
        "Yuksek Risk / Ret (12%+)": 3,
    }
    zone_sum = (
        grp.groupby("karar_bolgesi", observed=False)
        .agg(
            hucre_adedi=("musteri_adedi", "count"),
            musteri_adedi=("musteri_adedi", "sum"),
            temerrut_adedi=("temerrut_adedi", "sum"),
        )
        .reset_index()
    )
    zone_sum["matris"] = matrix_name
    zone_sum["portfoy_payi_yuzde"] = (zone_sum["musteri_adedi"] / n_total * 100).round(2)
    zone_sum["batik_payi_yuzde"] = (zone_sum["temerrut_adedi"] / bad_total * 100).round(2)
    zone_sum["ort_temerrut_orani_yuzde"] = (
        zone_sum["temerrut_adedi"] / zone_sum["musteri_adedi"] * 100
    ).round(2)
    zone_sum["_ord"] = zone_sum["karar_bolgesi"].map(zone_order)
    zone_sum = (
        zone_sum.sort_values("_ord")
        .drop(columns="_ord")
        .loc[
            :,
            [
                "matris",
                "karar_bolgesi",
                "hucre_adedi",
                "musteri_adedi",
                "portfoy_payi_yuzde",
                "temerrut_adedi",
                "batik_payi_yuzde",
                "ort_temerrut_orani_yuzde",
            ],
        ]
        .reset_index(drop=True)
    )
    return grp, zone_sum


def print_pivot_matrix(grp: pd.DataFrame, row_col: str, col_col: str, title: str) -> None:
    row_order = grp[[row_col]].drop_duplicates()[row_col].tolist()
    col_order = grp[[col_col]].drop_duplicates()[col_col].tolist()

    grp_disp = grp.copy()
    grp_disp["cell"] = grp_disp.apply(
        lambda r: f"{r['temerrut_orani_yuzde']:.1f}% ({int(r['musteri_adedi']):,}; {r['portfoy_payi_yuzde']:.1f}%)",
        axis=1,
    )
    piv = grp_disp.pivot(index=row_col, columns=col_col, values="cell").loc[row_order, col_order]

    print("\n" + "=" * 125)
    print(title)
    print("Hucre Formati: Temerrut % (Musteri Adedi; Portfoy Payi %)")
    print("=" * 125)
    print(piv.to_string())


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    fact = pd.read_csv(GOLD_DIR / "fact_applications.csv")
    dim_cust = pd.read_csv(GOLD_DIR / "dim_customer.csv")
    df = fact.merge(dim_cust, on="sk_id_curr", how="inner")
    assert len(df) == 60_000

    # Create ext_source_2 quartiles (Q1-Q4 + Eksik)
    q_labels = [
        "Q1 (En Dusuk Skor)",
        "Q2 (Alt-Orta Skor)",
        "Q3 (Ust-Orta Skor)",
        "Q4 (En Yuksek Skor)",
    ]
    q_sort_map = {
        "Q1 (En Dusuk Skor)": 1,
        "Q2 (Alt-Orta Skor)": 2,
        "Q3 (Ust-Orta Skor)": 3,
        "Q4 (En Yuksek Skor)": 4,
        "Eksik (NULL)": 5,
    }
    valid_mask = df["ext_source_2"].notna()
    q_bins, q_edges = pd.qcut(df.loc[valid_mask, "ext_source_2"], q=4, labels=q_labels, retbins=True)
    df["ext2_quartile"] = "Eksik (NULL)"
    df.loc[valid_mask, "ext2_quartile"] = q_bins.astype(str)
    df["ext2_quartile_sort"] = df["ext2_quartile"].map(q_sort_map)

    print(
        f"ext_source_2 Ceyrek Esikleri: "
        f"Q1=[{q_edges[0]:.4f}, {q_edges[1]:.4f}], "
        f"Q2=({q_edges[1]:.4f}, {q_edges[2]:.4f}], "
        f"Q3=({q_edges[2]:.4f}, {q_edges[3]:.4f}], "
        f"Q4=({q_edges[3]:.4f}, {q_edges[4]:.4f}]"
    )

    # Matrix 1: employment_band x prev_refusal_band
    m1_df, m1_zones = build_2d_matrix(
        df,
        row_col="employment_band",
        row_sort_col="employment_band_sort",
        col_col="prev_refusal_band",
        col_sort_col="prev_refusal_sort",
        matrix_name="Matris 1: employment_band x prev_refusal_band",
    )

    # Matrix 2: ext2_quartile x prev_refusal_band
    m2_df, m2_zones = build_2d_matrix(
        df,
        row_col="ext2_quartile",
        row_sort_col="ext2_quartile_sort",
        col_col="prev_refusal_band",
        col_sort_col="prev_refusal_sort",
        matrix_name="Matris 2: ext_source_2 x prev_refusal_band",
    )

    zones_all = pd.concat([m1_zones, m2_zones], ignore_index=True)

    # Save CSVs
    m1_df.to_csv(OUT_DIR / "s3_matrix1_employment_x_refusal.csv", index=False)
    m2_df.to_csv(OUT_DIR / "s3_matrix2_ext2_x_refusal.csv", index=False)
    zones_all.to_csv(OUT_DIR / "s3_policy_zone_summary.csv", index=False)

    print_pivot_matrix(
        m1_df,
        "employment_band",
        "prev_refusal_band",
        "MATRIS 1: employment_band x prev_refusal_band (N = 60,000)",
    )
    print_pivot_matrix(
        m2_df,
        "ext2_quartile",
        "prev_refusal_band",
        "MATRIS 2: ext_source_2 Ceyrekleri (Q1-Q4 + Eksik) x prev_refusal_band (N = 60,000)",
    )

    print("\n" + "=" * 115)
    print("KREDI POLITIKASI KARAR BOLGELERI OZETI (Otomatik Onay <6% | Manuel 6-12% | Yuksek Risk/Ret 12%+)")
    print("=" * 115)
    print(
        f"{'Matris':<46} {'Karar Bolgesi':<26} {'Huc':>3} {'Musteri':>8} "
        f"{'Pay%':>7} {'Batik':>6} {'Batik%':>7} {'Ort.%':>7}"
    )
    print("-" * 115)
    for _, r in zones_all.iterrows():
        print(
            f"{r['matris']:<46} {r['karar_bolgesi']:<26} {int(r['hucre_adedi']):>3} "
            f"{int(r['musteri_adedi']):>8,} {r['portfoy_payi_yuzde']:>6.2f}% "
            f"{int(r['temerrut_adedi']):>6,} {r['batik_payi_yuzde']:>6.2f}% "
            f"{r['ort_temerrut_orani_yuzde']:>6.2f}%"
        )
    print("=" * 115)


if __name__ == "__main__":
    main()

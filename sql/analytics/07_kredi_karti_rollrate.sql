USE hc_staging;

-- ============================================================================
-- GOREV 3.2: Kredi Karti Roll-Rate Gecis Matrisi (LAG Window Function)
-- Amac: Bir onceki aydaki (t-1) DPD kovasindan mevcut aydaki (t) DPD kovasina
--       iyilesme (cure) ve kotulesme (roll-forward) gecis oranlarini olcmek.
-- ============================================================================
WITH aylik_dpd_kova AS (
    SELECT
        SK_ID_PREV,
        MONTHS_BALANCE,
        CASE
            WHEN SK_DPD IS NULL OR SK_DPD = 0 THEN '0 DPD'
            WHEN SK_DPD <= 30 THEN '1-30 DPD'
            WHEN SK_DPD <= 60 THEN '31-60 DPD'
            WHEN SK_DPD <= 90 THEN '61-90 DPD'
            ELSE '90+ DPD'
        END AS mevcut_ay_kova,
        CASE
            WHEN SK_DPD IS NULL OR SK_DPD = 0 THEN 1
            WHEN SK_DPD <= 30 THEN 2
            WHEN SK_DPD <= 60 THEN 3
            WHEN SK_DPD <= 90 THEN 4
            ELSE 5
        END AS mevcut_ay_sira
    FROM credit_card_balance
),
onceki_ay_eslesme AS (
    SELECT
        SK_ID_PREV,
        MONTHS_BALANCE,
        mevcut_ay_kova,
        mevcut_ay_sira,
        LAG(MONTHS_BALANCE) OVER (
            PARTITION BY SK_ID_PREV
            ORDER BY MONTHS_BALANCE ASC
        ) AS onceki_ay,
        LAG(mevcut_ay_kova) OVER (
            PARTITION BY SK_ID_PREV
            ORDER BY MONTHS_BALANCE ASC
        ) AS onceki_ay_kova,
        LAG(mevcut_ay_sira) OVER (
            PARTITION BY SK_ID_PREV
            ORDER BY MONTHS_BALANCE ASC
        ) AS onceki_ay_sira
    FROM aylik_dpd_kova
)
SELECT
    onceki_ay_kova,
    mevcut_ay_kova,
    COUNT(*) AS gecis_adedi,
    ROUND(
        COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (PARTITION BY onceki_ay_kova),
        2
    ) AS gecis_orani_yuzde
FROM onceki_ay_eslesme
WHERE onceki_ay IS NOT NULL
  AND (MONTHS_BALANCE - onceki_ay) = 1
GROUP BY onceki_ay_kova, mevcut_ay_kova
ORDER BY MIN(onceki_ay_sira), MIN(mevcut_ay_sira);

/*
BULGULAR (Gorev 3.2 - Kredi Karti Roll-Rate Gecis Matrisi / 609.770 Ardisik Ay Gecisi):
- 0 DPD: %98.28 temiz kaliyor, %1.72'si 1-30 DPD'ye kayiyor.
- 1-30 DPD (Yuksek Iyilesme): %58.08'i 0 DPD'ye donuyor (Cure Rate), %37.66'si ayni bantta
  kaliyor, sadece %4.26'si 31+ DPD'ye kotulesiyor.
- 31-60 DPD (Kirilma Esigi): Tam iyilesme %26.38'e duserken kotulesme (61-90 + 90+)
  %51.31'e cikiyor; riskin kontrolden ciktigi ilk esik burasi.
- 61-90 DPD (Son Cikis): %78.07'si bir sonraki ay 90+ DPD'ye yuvarlaniyor; tam iyilesme %11.75.
- 90+ DPD (Yutan Durum / Absorbing State): %97.66'si 90+ DPD'de kalmaya devam ediyor,
  0 DPD'ye donus yalnizca %2.23. Erken tahsilat/yapilandirma aksiyonu 31-60 DPD bandinda
  devreye alinmali.
*/
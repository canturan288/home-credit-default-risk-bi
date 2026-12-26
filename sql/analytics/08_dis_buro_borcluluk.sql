USE hc_staging;

-- ============================================================================
-- GOREV 4.1-A: bureau On Veri Kalitesi ve CREDIT_ACTIVE Dagilimi
-- Amac: Dis kredi durumlarinin dagilimini ve AMT_CREDIT_SUM_DEBT kolonundaki
--       NULL / negatif kayitlari durum bazinda tespit etmek.
-- ============================================================================
SELECT
    CREDIT_ACTIVE,
    COUNT(*) AS kayit_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pay_yuzde,
    SUM(CASE WHEN AMT_CREDIT_SUM_DEBT IS NULL THEN 1 ELSE 0 END) AS bos_borc_adedi,
    SUM(CASE WHEN AMT_CREDIT_SUM_DEBT < 0 THEN 1 ELSE 0 END) AS negatif_borc_adedi
FROM bureau
GROUP BY CREDIT_ACTIVE
ORDER BY kayit_adedi DESC;

-- ============================================================================
-- GOREV 4.1-B: Aktif Dis Borc / Gelir Orani Bantlari vs. Temerrut (TARGET)
-- ============================================================================
WITH buro_ozet AS (
    SELECT
        SK_ID_CURR,
        SUM(CASE WHEN CREDIT_ACTIVE = 'Active' THEN 1 ELSE 0 END) AS aktif_kredi_adedi,
        SUM(
            CASE
                WHEN CREDIT_ACTIVE = 'Active' AND AMT_CREDIT_SUM_DEBT > 0
                THEN AMT_CREDIT_SUM_DEBT
                ELSE 0
            END
        ) AS toplam_aktif_dis_borc,
        MAX(
            CASE
                WHEN COALESCE(AMT_CREDIT_SUM_OVERDUE, 0) > 0
                  OR COALESCE(CREDIT_DAY_OVERDUE, 0) > 0
                THEN 1
                ELSE 0
            END
        ) AS dis_gecikme_var_mi
    FROM bureau
    GROUP BY SK_ID_CURR
)
SELECT
    CASE
        WHEN b.SK_ID_CURR IS NULL THEN 'Dis Buro Kaydi Yok'
        WHEN b.toplam_aktif_dis_borc = 0 THEN '0x (Aktif Dis Borc Yok)'
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 1 THEN '0 - 1x Gelir (Dusuk)'
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 3 THEN '1 - 3x Gelir (Orta)'
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 6 THEN '3 - 6x Gelir (Yuksek)'
        ELSE '6x+ Gelir (Asiri Borclu)'
    END AS dis_borc_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    SUM(a.TARGET) AS temerrut_adedi,
    ROUND(AVG(a.TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train a
LEFT JOIN buro_ozet b
    ON a.SK_ID_CURR = b.SK_ID_CURR
GROUP BY dis_borc_bandi
ORDER BY MIN(
    CASE
        WHEN b.SK_ID_CURR IS NULL THEN 6
        WHEN b.toplam_aktif_dis_borc = 0 THEN 1
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 1 THEN 2
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 3 THEN 3
        WHEN (b.toplam_aktif_dis_borc / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 6 THEN 4
        ELSE 5
    END
);

/*
BULGULAR (Gorev 4.1 - Dis Kredi Burosu Borcluluk Analizi / 284.643 Kayit, 60.000 Musteri):
- Veri Kalitesi (4.1-A): Kayitlarin %62.61'i Closed (178.202), %37.03'u Active (105.394),
  %0.37'si Sold (1.044) ve 3 kayit Bad debt. Active kredilerde 12.828 NULL (%12.17) ve
  1.245 negatif borc kaydi tespit edildi; toplam aktif borc hesabinda bunlar 0 kabul edildi.
- Monoton Risk Merdiveni (4.1-B): Aktif dis borc / gelir orani arttikca temerrut kesintisiz
  yukseliyor: 0x (%5.82) -> 0-1x (%7.46) -> 1-3x (%8.44) -> 3-6x (%8.93) -> 6x+ (%9.76).
  1-3x bandindan itibaren portfoy ortalamasi (%8.07) asiliyor.
- Thin-File / No-Hit Riski: Dis buro kaydi olmayan 8.600 musteri (%14.33 pay), %9.88 ile
  6x+ asiri borclu grubunu (%9.76) bile gecerek en yuksek temerrut oranina ulasti.
  Buro kaydi olup borcu 0 olanlar (%5.82) ile hic kaydi olmayanlar (%9.88) arasinda
  4.06 puanlik kritik bir risk farki var.
*/
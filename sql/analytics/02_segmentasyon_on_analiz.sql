USE hc_staging;

SELECT
    CASE
        WHEN FLOOR(ABS(DAYS_BIRTH) / 365.25) < 25 THEN '<25'
        WHEN FLOOR(ABS(DAYS_BIRTH) / 365.25) BETWEEN 25 AND 34 THEN '25-34'
        WHEN FLOOR(ABS(DAYS_BIRTH) / 365.25) BETWEEN 35 AND 44 THEN '35-44'
        WHEN FLOOR(ABS(DAYS_BIRTH) / 365.25) BETWEEN 45 AND 54 THEN '45-54'
        ELSE '55+'
    END AS yas_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    ROUND(AVG(AMT_CREDIT), 0) AS ortalama_kredi_tutari,
    SUM(TARGET) AS temerrut_adedi,
    ROUND(AVG(TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train
GROUP BY yas_bandi
ORDER BY MIN(ABS(DAYS_BIRTH));

/*
BULGULAR (60.000 musteri uzerinden):
- Yas arttikca temerrut orani istikrarli (monoton) sekilde dusuyor:
  <25 (%13.26) -> 25-34 (%10.44) -> 35-44 (%8.48) -> 45-54 (%7.03) -> 55+ (%5.16).
- En yuksek batma orani <25 grubunda ama portfoy payi kucuk (%4.02 / 320 batık).
- Mutlak zarar/adet acisindan en kritik segmentler 25-34 (1.480 batık) ve 35-44 (1.404 batık).
- En yuksek ortalama kredi tutari 45-54 yas grubunda (657.749) ve riski ortalamanin altinda.

KARAR (hc_gold / Power BI icin):
- Bu 5 yas bandi (age_band) riski cok net ayristirdigi icin dim_customer tablosuna
  birebir bu kirilimla eklenecek.
*/

-- ============================================================================
-- GOREV 1.2-B: Calisma Yili Bantlarina Gore Risk Profili
-- Amac: Kidem arttikca temerrut oraninin dusup dusmedigini ve anomali grubunu gormek.
-- ============================================================================
SELECT
    CASE
        WHEN DAYS_EMPLOYED > 0 THEN 'Emekli / Calismiyor (Anomali)'
        WHEN ABS(DAYS_EMPLOYED) / 365.25 < 1 THEN '<1 yil'
        WHEN ABS(DAYS_EMPLOYED) / 365.25 < 3 THEN '1-3 yil'
        WHEN ABS(DAYS_EMPLOYED) / 365.25 < 5 THEN '3-5 yil'
        WHEN ABS(DAYS_EMPLOYED) / 365.25 < 10 THEN '5-10 yil'
        ELSE '10+ yil'
    END AS calisma_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    ROUND(AVG(AMT_INCOME_TOTAL), 0) AS ortalama_gelir,
    ROUND(AVG(TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train
GROUP BY calisma_bandi
ORDER BY MIN(CASE WHEN DAYS_EMPLOYED > 0 THEN 999999 ELSE ABS(DAYS_EMPLOYED) END);
/*
BULGULAR (60.000 musteri uzerinden):
- Kidem arttikca temerrut orani duzenli dusuyor, ortalama gelir artiyor:
  <1 yil (%11.43) -> 1-3 yil (%11.38) -> 3-5 yil (%9.39) -> 5-10 yil (%7.42) -> 10+ yil (%4.99).
- 0-3 yil arasi calisanlar portfoyun %29.17'sini olusturuyor ve en riskli ana kitleyi temsil ediyor.
- Emekli / Calismiyor (Anomali) grubu en dusuk ortalama gelire (136.092) sahip olmasina ragmen
  %5.16 ile en guvenli ikinci segment (10+ yil calisanlara neredeyse esit).

KARAR (hc_gold / Power BI icin):
- dim_customer tablosunda bu 6'li calisma_bandi (employment_band) kirilimi birebir kullanilacak.
- Anomali grubu silinmeyecek, kendi etiketiyle ayri segment olarak raporlanacak.
*/

        
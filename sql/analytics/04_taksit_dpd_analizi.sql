USE hc_staging;

-- ============================================================================
-- GOREV 2.1-A: installments_payments Bos (NULL) Odeme Kontrolu
-- Amac: DPD ve eksik odeme hesabina gecmeden once bos kayitlari gormek.
-- ============================================================================
SELECT
    COUNT(*) AS toplam_taksit_satiri,
    SUM(CASE WHEN DAYS_ENTRY_PAYMENT IS NULL THEN 1 ELSE 0 END) AS bos_odeme_gunu_adedi,
    SUM(CASE WHEN AMT_PAYMENT IS NULL THEN 1 ELSE 0 END) AS bos_odeme_tutari_adedi,
    SUM(CASE WHEN DAYS_ENTRY_PAYMENT IS NULL OR AMT_PAYMENT IS NULL THEN 1 ELSE 0 END) AS herhangi_biri_bos_adedi
FROM installments_payments;

-- 1. Parca: Musteri bazli taksit ozetini gozle kontrol (CTE oncesi)
SELECT
    SK_ID_CURR,
    COUNT(*) AS toplam_taksit_satiri,
    MAX(
        CASE
            WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT
            THEN DAYS_ENTRY_PAYMENT - DAYS_INSTALMENT
            ELSE 0
        END
    ) AS max_dpd,
    SUM(CASE WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT THEN 1 ELSE 0 END) AS gec_odenen_taksit_adedi,
    SUM(CASE WHEN AMT_PAYMENT < AMT_INSTALMENT THEN 1 ELSE 0 END) AS eksik_odeme_adedi
FROM installments_payments
GROUP BY SK_ID_CURR
LIMIT 10;

-- ============================================================================
-- GOREV 2.1-B: Musteri Bazli Maksimum DPD Kovalari vs. Temerrut (TARGET)
-- ============================================================================
WITH taksit_ozet AS (
    SELECT
        SK_ID_CURR,
        COUNT(*) AS toplam_taksit_satiri,
        MAX(
            CASE
                WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT
                THEN DAYS_ENTRY_PAYMENT - DAYS_INSTALMENT
                ELSE 0
            END
        ) AS max_dpd,
        SUM(CASE WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT THEN 1 ELSE 0 END) AS gec_odenen_taksit_adedi,
        SUM(CASE WHEN AMT_PAYMENT < AMT_INSTALMENT THEN 1 ELSE 0 END) AS eksik_odeme_adedi
    FROM installments_payments
    GROUP BY SK_ID_CURR
)
SELECT
    CASE
        WHEN t.SK_ID_CURR IS NULL THEN 'Taksit Gecmisi Yok'
        WHEN t.max_dpd = 0 THEN '0 DPD (Hic Gecikmedi)'
        WHEN t.max_dpd <= 30 THEN '1-30 DPD'
        WHEN t.max_dpd <= 60 THEN '31-60 DPD'
        WHEN t.max_dpd <= 90 THEN '61-90 DPD'
        ELSE '90+ DPD'
    END AS dpd_kovasi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    SUM(a.TARGET) AS temerrut_adedi,
    ROUND(AVG(a.TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train a
LEFT JOIN taksit_ozet t
    ON a.SK_ID_CURR = t.SK_ID_CURR
GROUP BY dpd_kovasi
ORDER BY MIN(
    CASE
        WHEN t.SK_ID_CURR IS NULL THEN 6
        WHEN t.max_dpd = 0 THEN 1
        WHEN t.max_dpd <= 30 THEN 2
        WHEN t.max_dpd <= 60 THEN 3
        WHEN t.max_dpd <= 90 THEN 4
        ELSE 5
    END
)

/*
BULGULAR (Görev 2.1 - Taksit Gecikme / DPD Analizi):
- Veri Kalitesi (2.1-A): 2.260.544 taksit satırının yalnızca 484'ünde (%0.02)
  DAYS_ENTRY_PAYMENT ve AMT_PAYMENT birlikte NULL. DPD hesabını bozmamak için
  CASE WHEN ile güvenli şekilde 0 tarafında ele alındı.
- Risk Trendi (2.1-B): Gecikme arttıkça temerrüt oranı düzenli yükseliyor:
  0 DPD (%6.81) -> 1-30 DPD (%9.15) -> 31-60 DPD (%10.86) -> 61-90 DPD (%12.58).
- Oran vs. Hacim: En yüksek temerrüt oranı 61-90 DPD (%12.58, 40 batık) olsa da
  portföydeki mutlak batık yükünün en büyük kısmı 1-30 DPD kovasında (2.429 batık, %44.26 pay).
- 90+ DPD Gözlemi (%10.11): 61-90 DPD'ye göre hafif düşüşte; bunun olası sebepleri
  onaylanmış müşterilerdeki seçim yanlılığı (selection bias) ve MAX(DPD) metriğinin
  yıllar önceki tek seferlik gecikmeleri de bu kovayas dahil etmesi.
- Yeni Müşteriler: Taksit geçmişi olmayan 3.082 müşteri %6.52 ile en düşük temerrüt
  oranına sahip (muhtemelen daha sıkı kredi onay filtresi/düşük limit).
*/

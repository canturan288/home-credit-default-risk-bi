USE hc_staging;

-- ============================================================================
-- GOREV 3.1-A: credit_card_balance On Veri Kalitesi Kontrolu
-- Amac: Limit kullanim orani hesabindan once 0 limit, negatif bakiye ve
--       limit asimi kayitlarini tespit etmek.
-- ============================================================================
SELECT
    COUNT(*) AS toplam_ekstre_satiri,
    SUM(CASE WHEN AMT_CREDIT_LIMIT_ACTUAL = 0 OR AMT_CREDIT_LIMIT_ACTUAL IS NULL THEN 1 ELSE 0 END) AS sifir_veya_bos_limit_adedi,
    SUM(CASE WHEN AMT_BALANCE < 0 THEN 1 ELSE 0 END) AS negatif_bakiye_adedi,
    SUM(CASE WHEN AMT_BALANCE > AMT_CREDIT_LIMIT_ACTUAL THEN 1 ELSE 0 END) AS limit_asimi_adedi
FROM credit_card_balance;

-- ============================================================================
-- GOREV 3.1-B (1. Parca): Musteri bazli limit kullanim ozetini gozle kontrol
-- ============================================================================
SELECT
    SK_ID_CURR,
    COUNT(*) AS aktif_ekstre_sayisi,
    ROUND(
        AVG(
            (CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END)
            / AMT_CREDIT_LIMIT_ACTUAL
        ) * 100,
        2
    ) AS ort_kullanim_yuzde,
    ROUND(
        AVG(
            CASE
                WHEN MONTHS_BALANCE >= -6
                THEN (CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END)
                     / AMT_CREDIT_LIMIT_ACTUAL
                ELSE NULL
            END
        ) * 100,
        2
    ) AS son_6_ay_ort_kullanim_yuzde
FROM credit_card_balance
WHERE AMT_CREDIT_LIMIT_ACTUAL > 0
GROUP BY SK_ID_CURR
LIMIT 10;

-- ============================================================================
-- GOREV 3.1-B (2. Parca): Limit Kullanim Bantlari vs. Temerrut (TARGET)
-- ============================================================================
WITH kart_kullanim_ozet AS (
    SELECT
        SK_ID_CURR,
        AVG(
            (CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END)
            / AMT_CREDIT_LIMIT_ACTUAL
        ) AS ort_kullanim_orani,
        AVG(
            CASE
                WHEN MONTHS_BALANCE >= -6
                THEN (CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END)
                     / AMT_CREDIT_LIMIT_ACTUAL
                ELSE NULL
            END
        ) AS son_6_ay_ort_kullanim_orani
    FROM credit_card_balance
    WHERE AMT_CREDIT_LIMIT_ACTUAL > 0
    GROUP BY SK_ID_CURR
)
SELECT
    CASE
        WHEN k.SK_ID_CURR IS NULL THEN 'Kredi Karti Gecmisi Yok'
        WHEN k.ort_kullanim_orani = 0 THEN '0% (Karti Kullanmamis)'
        WHEN k.ort_kullanim_orani <= 0.30 THEN '1% - 30% (Dusuk)'
        WHEN k.ort_kullanim_orani <= 0.60 THEN '31% - 60% (Orta)'
        WHEN k.ort_kullanim_orani <= 0.85 THEN '61% - 85% (Yuksek)'
        ELSE '85%+ (Kritik / Limit Sinirinda)'
    END AS kullanim_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    SUM(a.TARGET) AS temerrut_adedi,
    ROUND(AVG(a.TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train a
LEFT JOIN kart_kullanim_ozet k
    ON a.SK_ID_CURR = k.SK_ID_CURR
GROUP BY kullanim_bandi
ORDER BY MIN(
    CASE
        WHEN k.SK_ID_CURR IS NULL THEN 6
        WHEN k.ort_kullanim_orani = 0 THEN 1
        WHEN k.ort_kullanim_orani <= 0.30 THEN 2
        WHEN k.ort_kullanim_orani <= 0.60 THEN 3
        WHEN k.ort_kullanim_orani <= 0.85 THEN 4
        ELSE 5
    END
);

/*
BULGULAR (Gorev 3.1 - Kredi Karti Limit Kullanim Orani Analizi):
- Veri Kalitesi (3.1-A): 626.701 ekstre satirinin 123.347'sinde (%19.68) limit 0/bos,
  358'inde (%0.06) negatif/alacakli bakiye, 55.909'unda (%8.92) limit asimi tespit edildi.
  Sifira bolme hatasini onlemek icin AMT_CREDIT_LIMIT_ACTUAL > 0 filtrelendi ve
  negatif bakiyeler 0 kabul edildi.
- Kusursuz Risk Merdiveni (3.1-B): Limit kullanimi arttikca temerrut orani kesintisiz
  yukseliyor: 0% (%5.46) -> 1-30% (%6.31) -> 31-60% (%8.71) -> 61-85% (%12.05) -> 85%+ (%18.71).
- En Guclu Sinyal: 85%+ (Kritik) bandindaki temerrut orani (%18.71), 0% bandinin 3.4 kati
  ve genel portfoy ortalamasinin (%8.07) 2.3 kati. Portfoyun yalnizca %2.51'ini (1.507 kisi)
  olusturmasina ragmen, 3.4 kat daha buyuk olan 0% bandi (5.151 kisi, 281 batik) ile ayni
  sayida batik (282) uretiyor.
- Kart Gecmisi Yok: 43.321 musteri (%72.20 pay, %7.88 temerrut). Yalnizca 0 limitli ekstresi
  olan 160 musteri de aktif limit filtresi nedeniyle bu grupta yer aliyor.
*/

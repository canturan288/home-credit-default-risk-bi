USE hc_staging;

-- ============================================================================
-- GOREV 4.2-A: previous_application Durum Dagilimi (NAME_CONTRACT_STATUS)
-- Amac: Gecmis basvurularin onay, iptal ve ret oranlarini tespit etmek.
-- ============================================================================
SELECT
    NAME_CONTRACT_STATUS,
    COUNT(*) AS basvuru_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pay_yuzde
FROM previous_application
GROUP BY NAME_CONTRACT_STATUS
ORDER BY basvuru_adedi DESC;

-- ============================================================================
-- GOREV 4.2-B: Gecmis Basvuru Ret Orani Bantlari vs. Temerrut (TARGET)
-- ============================================================================
WITH gecmis_basvuru_ozet AS (
    SELECT
        SK_ID_CURR,
        COUNT(*) AS toplam_gecmis_basvuru,
        SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Approved' THEN 1 ELSE 0 END) AS onaylanan_adedi,
        SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Refused' THEN 1 ELSE 0 END) AS reddedilen_adedi,
        SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Refused' THEN 1 ELSE 0 END) * 1.0
            / COUNT(*) AS ret_orani
    FROM previous_application
    GROUP BY SK_ID_CURR
)
SELECT
    CASE
        WHEN p.SK_ID_CURR IS NULL THEN 'Gecmis Basvuru Yok'
        WHEN p.ret_orani = 0 THEN '0% (Hic Reddedilmedi)'
        WHEN p.ret_orani <= 0.25 THEN '1% - 25% (Dusuk Ret)'
        WHEN p.ret_orani <= 0.50 THEN '25% - 50% (Orta Ret)'
        ELSE '50%+ (Yuksek Ret)'
    END AS ret_orani_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    SUM(a.TARGET) AS temerrut_adedi,
    ROUND(AVG(a.TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train a
LEFT JOIN gecmis_basvuru_ozet p
    ON a.SK_ID_CURR = p.SK_ID_CURR
GROUP BY ret_orani_bandi
ORDER BY MIN(
    CASE
        WHEN p.SK_ID_CURR IS NULL THEN 5
        WHEN p.ret_orani = 0 THEN 1
        WHEN p.ret_orani <= 0.25 THEN 2
        WHEN p.ret_orani <= 0.50 THEN 3
        ELSE 4
    END
);

/*
BULGULAR (Gorev 4.2 - Gecmis Basvuru Ret Orani Analizi / 276.050 Basvuru, 60.000 Musteri):
- Durum Dagilimi (4.2-A): Approved %62.60 (172.815), Canceled %18.43 (50.889),
  Refused %17.40 (48.022), Unused offer %1.57 (4.324). Musteri kaynakli iptal/vazgecmeler
  (%20.00) dislandiginda bankanin gercek karar odakli ret orani %21.75 (48.022 / 220.837).
- Monoton Artıs ve Kirilma Esigi (4.2-B): Ret orani arttikca temerrut kesintisiz yukseliyor:
  0% (%7.09) -> 1-25% (%7.54) -> 25-50% (%11.78) -> 50%+ (%15.57).
  Asil sicrama %25 esiginde (+4.24 puan) yasaniyor. 50%+ bandi (%15.57), 0% bandinin
  2.20 kati ve portfoy ortalamasinin (%8.07) 1.93 kati risk tasiyor.
- Batik Yogunlasmasi: %25 uzeri ret gecmisine sahip iki bant (25-50% + 50%+), portfoyun
  yalnizca %17.30'unu (10.381 kisi) olusturmasina ragmen toplam batiklarin %26.92'sini
  (1.304 / 4.844) tek basina uretiyor.
- Capraz Icgoru (Gecmis Basvuru Yok): 3.204 musteri (%5.34 pay) %6.49 ile en dusuk
  temerrut oranina sahip. bureau'daki "Kayit Yok" (%9.88 - en riskli) grubunun aksine,
  Home Credit'e ilk kez basvuranlar daha dusuk kredi istahi nedeniyle en guvenli segment.
*/
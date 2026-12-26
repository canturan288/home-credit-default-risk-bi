USE hc_staging;
SELECT COUNT(*) AS toplam_musteri
FROM application_train;
-- ============================================================================
-- GOREV 1.1-A: Ana Tabloda (application_train) Eksik Veri (NULL) Raporu
-- Amac: Risk analizinde kullanacagimiz 7 temel kolondaki bos kayitlari gormek.
-- ============================================================================
SELECT
	COUNT(*) AS toplam_satir,
    COUNT(*) - COUNT(AMT_INCOME_TOTAL) AS gelir_null,
    COUNT(*) - COUNT(OCCUPATION_TYPE) AS meslek_null,
    COUNT(*) - COUNT(AMT_CREDIT) AS kredi_tutari,
    COUNT(*) - COUNT(AMT_ANNUITY) AS aylik_taksit_tutari,
    COUNT(*) - COUNT(EXT_SOURCE_1) AS dis_kredi_skoru1,
    COUNT(*) - COUNT(EXT_SOURCE_2) AS dis_kredi_skoru2,
	COUNT(*) - COUNT(EXT_SOURCE_3) AS dis_kredi_skoru3
FROM application_train;
/*
BULGULAR (60.000 musteri uzerinden):
- Gelir (0) ve Kredi Tutari (0): Hic eksik yok, oran hesaplarina tamamen hazir.
- Aylik Taksit: Sadece 3 kayit bos (%0.005).
- Meslek: 18.879 kayit bos (%31.5). Emekli veya kayit disi calisanlardan gelebilir.
- Dis Kredi Skorlari: EXT_SOURCE_1 (%56.3) ve EXT_SOURCE_3 (%19.9) yuksek oranda bos;
  en dolu ve guvenilir skor EXT_SOURCE_2 (123 bos / %0.2).

KARAR (hc_gold / Power BI icin):
- Bos meslek satirlari silinmeyecek, 'Bilinmiyor' kategorisine alinacak.
- Taksit/Gelir orani hesaplarken 3 bos kayit icin NULL kontrolu yapilacak.
- Ana kredi skoru kiriliminda EXT_SOURCE_2 temel alinacak.
*/

-- ============================================================================
-- GOREV 1.1-B: DAYS_EMPLOYED Anomalisi vs Normal Calisan Risk Karsilastirmasi
-- Amac: DAYS_EMPLOYED > 0 (sistem kodu) grubunun portfoy payini ve temerrut oranini gormek.
-- ============================================================================
SELECT
    CASE
        WHEN DAYS_EMPLOYED > 0 THEN 'Anomali'
        ELSE 'Normal'
    END AS durum,
    COUNT(*) AS musteri_adedi
FROM application_train
GROUP BY durum;
   
SELECT
    CASE
        WHEN DAYS_EMPLOYED > 0 THEN 'Anomali'
        ELSE 'Normal'
    END AS durum,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100 /(SELECT COUNT(*) FROM application_train),2) AS portfoy_payi_yuzde,
    ROUND(AVG(TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train
GROUP BY durum;

/*
BULGULAR (60.000 musteri uzerinden):
- Normal (<=0): 49.222 musteri (%82.04 pay) -> %8.71 temerrut orani.
- Anomali (>0): 10.778 musteri (%17.96 pay) -> %5.16 temerrut orani.
- Anomali grubu (agirlikli olarak emekliler / sistem kodu 365243) portfoyun
  neredeyse beste birini olusturuyor ve normal calisanlara gore belirgin sekilde
  daha dusuk riskli.

KARAR (hc_gold / Power BI icin):
- Bu 10.778 satir kesinlikle silinmeyecek.
- Calisma yili (years_employed) hesaplarken >0 olan degerler NULL yapilacak
  ki ortalama calisma suresi bozulmasin.
- Ayrica bu kitleyi kaybetmemek icin 'is_employed_anomaly' (veya 'Emekli / Calismiyor')
  seklinde ayri bir bayrak/etiket kolonu uretilecek.
*/



   
   
   
   
   
    
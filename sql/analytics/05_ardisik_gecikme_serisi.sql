USE hc_staging;

-- ============================================================================
-- 1. ADIM (CANLI TEST): Tek musteride Gaps & Islands mantigini gozle gormek
-- ============================================================================
WITH taksit_tekil AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        NUM_INSTALMENT_NUMBER,
        CASE
            WHEN MAX(DAYS_ENTRY_PAYMENT) > MIN(DAYS_INSTALMENT) THEN 1
            ELSE 0
        END AS gec_mi
    FROM installments_payments
    WHERE SK_ID_CURR = 100041
    GROUP BY SK_ID_CURR, SK_ID_PREV, NUM_INSTALMENT_NUMBER
)
SELECT
    SK_ID_CURR,
    SK_ID_PREV,
    NUM_INSTALMENT_NUMBER AS taksit_no,
    ROW_NUMBER() OVER (
        PARTITION BY SK_ID_CURR, SK_ID_PREV
        ORDER BY NUM_INSTALMENT_NUMBER
    ) AS sira_no,
    CAST(NUM_INSTALMENT_NUMBER AS SIGNED)
      - CAST(ROW_NUMBER() OVER (
            PARTITION BY SK_ID_CURR, SK_ID_PREV
            ORDER BY NUM_INSTALMENT_NUMBER
        ) AS SIGNED) AS ada_grubu
FROM taksit_tekil
WHERE gec_mi = 1
ORDER BY SK_ID_PREV, NUM_INSTALMENT_NUMBER;


-- ============================================================================
-- GOREV 2.2: Ardisik Gecikme Serileri (Gaps & Islands) vs. Temerrut (TARGET)
-- ============================================================================
WITH taksit_tekil AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        NUM_INSTALMENT_NUMBER,
        CASE
            WHEN MAX(DAYS_ENTRY_PAYMENT) > MIN(DAYS_INSTALMENT) THEN 1
            ELSE 0
        END AS gec_mi
    FROM installments_payments
    GROUP BY SK_ID_CURR, SK_ID_PREV, NUM_INSTALMENT_NUMBER
),
gecmisi_olanlar AS (
    SELECT DISTINCT SK_ID_CURR
    FROM taksit_tekil
),
geciken_adalar AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        NUM_INSTALMENT_NUMBER,
        CAST(NUM_INSTALMENT_NUMBER AS SIGNED)
          - CAST(ROW_NUMBER() OVER (
                PARTITION BY SK_ID_CURR, SK_ID_PREV
                ORDER BY NUM_INSTALMENT_NUMBER
            ) AS SIGNED) AS ada_grubu
    FROM taksit_tekil
    WHERE gec_mi = 1
),
seri_uzunluklari AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        ada_grubu,
        COUNT(*) AS seri_uzunlugu
    FROM geciken_adalar
    GROUP BY SK_ID_CURR, SK_ID_PREV, ada_grubu
),
musteri_max_seri AS (
    SELECT
        SK_ID_CURR,
        MAX(seri_uzunlugu) AS max_ardisik_gecikme
    FROM seri_uzunluklari
    GROUP BY SK_ID_CURR
)
SELECT
    CASE
        WHEN g.SK_ID_CURR IS NULL THEN 'Taksit Gecmisi Yok'
        WHEN m.max_ardisik_gecikme IS NULL THEN '0 (Hic Gecikmedi)'
        WHEN m.max_ardisik_gecikme = 1 THEN '1 (Tekil Gecikme)'
        WHEN m.max_ardisik_gecikme <= 3 THEN '2-3 Ardisik Gecikme'
        WHEN m.max_ardisik_gecikme <= 6 THEN '4-6 Ardisik Gecikme'
        ELSE '7+ Ardisik Gecikme'
    END AS gecikme_serisi_bandi,
    COUNT(*) AS musteri_adedi,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS portfoy_payi_yuzde,
    SUM(a.TARGET) AS temerrut_adedi,
    ROUND(AVG(a.TARGET) * 100, 2) AS temerrut_orani_yuzde
FROM application_train a
LEFT JOIN gecmisi_olanlar g
    ON a.SK_ID_CURR = g.SK_ID_CURR
LEFT JOIN musteri_max_seri m
    ON a.SK_ID_CURR = m.SK_ID_CURR
GROUP BY gecikme_serisi_bandi
ORDER BY MIN(
    CASE
        WHEN g.SK_ID_CURR IS NULL THEN 6
        WHEN m.max_ardisik_gecikme IS NULL THEN 1
        WHEN m.max_ardisik_gecikme = 1 THEN 2
        WHEN m.max_ardisik_gecikme <= 3 THEN 3
        WHEN m.max_ardisik_gecikme <= 6 THEN 4
        ELSE 5
    END
);

/*
BULGULAR (Gorev 2.2 - Ardisik Gecikme Serileri / Gaps & Islands):
- Risk Trendi: Hic gecikmeyenlerden (%6.82) baslayarak tekil gecikmede (%8.81),
  2-3 ardisik gecikmede (%9.65) ve 4-6 ardisik gecikmede (%10.27) temerrut orani
  duzenli yukseliyor.
- 7+ Ardisik Gecikme (%9.20): 4-6 bandina gore hafif gevseme var; bunun arkasinda
  onaylanmis musterilerdeki secilim yanliligi (selection bias) ve maas/vade uyumsuzlugu
  nedeniyle her ay 1-2 gun gec ama duzenli odeyen musterilerin bu gruba girmesi olabilir.
- Taksit Gecmisi Yok: 3.082 musteri, %6.52 temerrut orani (Gorev 2.1 ile birebir tutarli).
*/
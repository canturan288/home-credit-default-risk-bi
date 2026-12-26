-- ============================================================================
-- Home Credit Default Risk — Populate hc_gold Star Schema from hc_staging
-- Incorporates all cleaning rules & risk segments validated in Modules 1-4.
-- Reference Date: 2025-12-31
-- ============================================================================

USE hc_gold;

-- ============================================================================
-- 1. POPULATE dim_date (2017-01-01 to 2025-12-31 — 9 full calendar years)
-- ============================================================================
SET SESSION cte_max_recursion_depth = 4000;

INSERT INTO dim_date (
    date_key, full_date, `year`, `quarter`, quarter_label,
    `month`, month_name, `year_month`, month_start_key
)
WITH RECURSIVE cal AS (
    SELECT DATE('2017-01-01') AS dt
    UNION ALL
    SELECT DATE_ADD(dt, INTERVAL 1 DAY)
    FROM cal
    WHERE dt < DATE('2025-12-31')
)
SELECT
    CAST(DATE_FORMAT(dt, '%Y%m%d') AS UNSIGNED)        AS date_key,
    dt                                                 AS full_date,
    YEAR(dt)                                           AS `year`,
    QUARTER(dt)                                        AS `quarter`,
    CONCAT(YEAR(dt), '-Q', QUARTER(dt))                AS quarter_label,
    MONTH(dt)                                          AS `month`,
    MONTHNAME(dt)                                      AS month_name,
    DATE_FORMAT(dt, '%Y-%m')                           AS `year_month`,
    CAST(DATE_FORMAT(dt, '%Y%m01') AS UNSIGNED)        AS month_start_key
FROM cal;

-- ============================================================================
-- 2. POPULATE dim_credit_type
-- ============================================================================
INSERT INTO dim_credit_type (credit_type_name)
SELECT DISTINCT NAME_CONTRACT_TYPE
FROM hc_staging.application_train
WHERE NAME_CONTRACT_TYPE IS NOT NULL
ORDER BY NAME_CONTRACT_TYPE;

-- ============================================================================
-- 3. POPULATE dim_dpd_bucket
-- ============================================================================
INSERT INTO dim_dpd_bucket (dpd_bucket_id, dpd_bucket_label, sort_order, is_delinquent)
VALUES
    (0, '0 DPD',     1, 0),
    (1, '1-30 DPD',  2, 1),
    (2, '31-60 DPD', 3, 1),
    (3, '61-90 DPD', 4, 1),
    (4, '90+ DPD',   5, 1);

-- ============================================================================
-- 4. POPULATE dim_customer (60,000 rows)
-- ============================================================================
INSERT INTO dim_customer (
    sk_id_curr, code_gender, age_years, age_band, age_band_sort,
    employment_years, is_employed_anomaly, employment_band, employment_band_sort,
    name_income_type, name_education_type, name_family_status, name_housing_type,
    occupation_type, region_rating_client, cnt_children, flag_own_car, flag_own_realty
)
WITH base AS (
    SELECT
        SK_ID_CURR,
        CODE_GENDER,
        FLOOR(ABS(DAYS_BIRTH) / 365.25) AS age_years,
        DAYS_EMPLOYED,
        CASE WHEN DAYS_EMPLOYED > 0 THEN NULL ELSE ROUND(ABS(DAYS_EMPLOYED) / 365.25, 2) END AS emp_years,
        NAME_INCOME_TYPE,
        NAME_EDUCATION_TYPE,
        NAME_FAMILY_STATUS,
        NAME_HOUSING_TYPE,
        COALESCE(OCCUPATION_TYPE, 'Bilinmiyor') AS occupation_type,
        REGION_RATING_CLIENT,
        CNT_CHILDREN,
        FLAG_OWN_CAR,
        FLAG_OWN_REALTY
    FROM hc_staging.application_train
)
SELECT
    SK_ID_CURR,
    CODE_GENDER,
    age_years,
    CASE
        WHEN age_years < 25 THEN '<25'
        WHEN age_years BETWEEN 25 AND 34 THEN '25-34'
        WHEN age_years BETWEEN 35 AND 44 THEN '35-44'
        WHEN age_years BETWEEN 45 AND 54 THEN '45-54'
        ELSE '55+'
    END AS age_band,
    CASE
        WHEN age_years < 25 THEN 1
        WHEN age_years BETWEEN 25 AND 34 THEN 2
        WHEN age_years BETWEEN 35 AND 44 THEN 3
        WHEN age_years BETWEEN 45 AND 54 THEN 4
        ELSE 5
    END AS age_band_sort,
    emp_years,
    CASE WHEN DAYS_EMPLOYED > 0 THEN 1 ELSE 0 END AS is_employed_anomaly,
    CASE
        WHEN DAYS_EMPLOYED > 0 THEN 'Emekli / Calismiyor (Anomali)'
        WHEN emp_years < 1 THEN '<1 yil'
        WHEN emp_years < 3 THEN '1-3 yil'
        WHEN emp_years < 5 THEN '3-5 yil'
        WHEN emp_years < 10 THEN '5-10 yil'
        ELSE '10+ yil'
    END AS employment_band,
    CASE
        WHEN DAYS_EMPLOYED > 0 THEN 6
        WHEN emp_years < 1 THEN 1
        WHEN emp_years < 3 THEN 2
        WHEN emp_years < 5 THEN 3
        WHEN emp_years < 10 THEN 4
        ELSE 5
    END AS employment_band_sort,
    NAME_INCOME_TYPE,
    NAME_EDUCATION_TYPE,
    NAME_FAMILY_STATUS,
    NAME_HOUSING_TYPE,
    occupation_type,
    REGION_RATING_CLIENT,
    CNT_CHILDREN,
    FLAG_OWN_CAR,
    FLAG_OWN_REALTY
FROM base;

-- ============================================================================
-- 5. POPULATE fact_applications (60,000 rows — Indexed Temp Tables for Speed)
-- ============================================================================
DROP TEMPORARY TABLE IF EXISTS tmp_inst_summary;
CREATE TEMPORARY TABLE tmp_inst_summary (PRIMARY KEY (SK_ID_CURR)) AS
SELECT
    SK_ID_CURR,
    COUNT(*) AS total_installments,
    CAST(MAX(CASE WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT THEN DAYS_ENTRY_PAYMENT - DAYS_INSTALMENT ELSE 0 END) AS SIGNED) AS max_dpd,
    SUM(CASE WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT THEN 1 ELSE 0 END) AS late_installment_cnt,
    SUM(CASE WHEN AMT_PAYMENT < AMT_INSTALMENT THEN 1 ELSE 0 END) AS underpayment_cnt
FROM hc_staging.installments_payments
GROUP BY SK_ID_CURR;

DROP TEMPORARY TABLE IF EXISTS tmp_inst_streaks;
CREATE TEMPORARY TABLE tmp_inst_streaks (PRIMARY KEY (SK_ID_CURR)) AS
WITH inst_unique AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        NUM_INSTALMENT_NUMBER,
        CASE WHEN MAX(DAYS_ENTRY_PAYMENT) > MIN(DAYS_INSTALMENT) THEN 1 ELSE 0 END AS is_late
    FROM hc_staging.installments_payments
    GROUP BY SK_ID_CURR, SK_ID_PREV, NUM_INSTALMENT_NUMBER
),
inst_islands AS (
    SELECT
        SK_ID_CURR,
        SK_ID_PREV,
        CAST(NUM_INSTALMENT_NUMBER AS SIGNED)
          - CAST(ROW_NUMBER() OVER (PARTITION BY SK_ID_CURR, SK_ID_PREV ORDER BY NUM_INSTALMENT_NUMBER) AS SIGNED) AS island_grp
    FROM inst_unique
    WHERE is_late = 1
)
SELECT
    SK_ID_CURR,
    MAX(streak_len) AS max_late_streak
FROM (
    SELECT SK_ID_CURR, SK_ID_PREV, island_grp, COUNT(*) AS streak_len
    FROM inst_islands
    GROUP BY SK_ID_CURR, SK_ID_PREV, island_grp
) s
GROUP BY SK_ID_CURR;

DROP TEMPORARY TABLE IF EXISTS tmp_cc_summary;
CREATE TEMPORARY TABLE tmp_cc_summary (PRIMARY KEY (SK_ID_CURR)) AS
SELECT
    SK_ID_CURR,
    AVG((CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END) / AMT_CREDIT_LIMIT_ACTUAL) AS avg_cc_utilization,
    AVG(
        CASE
            WHEN MONTHS_BALANCE >= -6
            THEN (CASE WHEN AMT_BALANCE < 0 THEN 0 ELSE AMT_BALANCE END) / AMT_CREDIT_LIMIT_ACTUAL
            ELSE NULL
        END
    ) AS last_6m_cc_utilization
FROM hc_staging.credit_card_balance
WHERE AMT_CREDIT_LIMIT_ACTUAL > 0
GROUP BY SK_ID_CURR;

DROP TEMPORARY TABLE IF EXISTS tmp_bureau_summary;
CREATE TEMPORARY TABLE tmp_bureau_summary (PRIMARY KEY (SK_ID_CURR)) AS
SELECT
    SK_ID_CURR,
    SUM(CASE WHEN CREDIT_ACTIVE = 'Active' THEN 1 ELSE 0 END) AS bureau_active_cnt,
    SUM(CASE WHEN CREDIT_ACTIVE = 'Active' AND AMT_CREDIT_SUM_DEBT > 0 THEN AMT_CREDIT_SUM_DEBT ELSE 0 END) AS bureau_active_debt,
    MAX(CASE WHEN COALESCE(AMT_CREDIT_SUM_OVERDUE, 0) > 0 OR COALESCE(CREDIT_DAY_OVERDUE, 0) > 0 THEN 1 ELSE 0 END) AS bureau_has_overdue
FROM hc_staging.bureau
GROUP BY SK_ID_CURR;

DROP TEMPORARY TABLE IF EXISTS tmp_prev_summary;
CREATE TEMPORARY TABLE tmp_prev_summary (PRIMARY KEY (SK_ID_CURR)) AS
SELECT
    SK_ID_CURR,
    COUNT(*) AS prev_app_cnt,
    SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Approved' THEN 1 ELSE 0 END) AS prev_approved_cnt,
    SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Refused' THEN 1 ELSE 0 END) AS prev_refused_cnt,
    SUM(CASE WHEN NAME_CONTRACT_STATUS = 'Refused' THEN 1 ELSE 0 END) / COUNT(*) AS prev_refusal_rate
FROM hc_staging.previous_application
GROUP BY SK_ID_CURR;

INSERT INTO fact_applications (
    sk_id_curr, credit_type_id, target,
    amt_income_total, amt_credit, amt_annuity, amt_goods_price,
    credit_to_income, annuity_to_income, ltv_ratio, ext_source_2, ext_source_3,
    has_installment_hist, total_installments, max_dpd, dpd_bucket_label, dpd_bucket_sort,
    late_installment_cnt, underpayment_cnt, max_late_streak, late_streak_band, late_streak_sort,
    has_active_cc_hist, avg_cc_utilization, last_6m_cc_utilization, cc_util_band, cc_util_sort,
    has_bureau_hist, bureau_active_cnt, bureau_active_debt, bureau_debt_to_income,
    bureau_debt_band, bureau_debt_sort, bureau_has_overdue,
    has_prev_app_hist, prev_app_cnt, prev_approved_cnt, prev_refused_cnt,
    prev_refusal_rate, prev_refusal_band, prev_refusal_sort,
    risk_flag_count, risk_segment, risk_segment_sort
)
WITH joined AS (
    SELECT
        a.SK_ID_CURR,
        ct.credit_type_id,
        a.TARGET,
        a.AMT_INCOME_TOTAL,
        a.AMT_CREDIT,
        a.AMT_ANNUITY,
        a.AMT_GOODS_PRICE,
        ROUND(a.AMT_CREDIT / NULLIF(a.AMT_INCOME_TOTAL, 0), 4) AS credit_to_income,
        ROUND(a.AMT_ANNUITY / NULLIF(a.AMT_INCOME_TOTAL, 0), 4) AS annuity_to_income,
        ROUND(a.AMT_CREDIT / NULLIF(a.AMT_GOODS_PRICE, 0), 4) AS ltv_ratio,
        a.EXT_SOURCE_2,
        a.EXT_SOURCE_3,

        CASE WHEN i.SK_ID_CURR IS NOT NULL THEN 1 ELSE 0 END AS has_installment_hist,
        COALESCE(i.total_installments, 0) AS total_installments,
        i.max_dpd,
        CASE
            WHEN i.SK_ID_CURR IS NULL THEN 'Taksit Gecmisi Yok'
            WHEN i.max_dpd = 0 THEN '0 DPD (Hic Gecikmedi)'
            WHEN i.max_dpd <= 30 THEN '1-30 DPD'
            WHEN i.max_dpd <= 60 THEN '31-60 DPD'
            WHEN i.max_dpd <= 90 THEN '61-90 DPD'
            ELSE '90+ DPD'
        END AS dpd_bucket_label,
        CASE
            WHEN i.SK_ID_CURR IS NULL THEN 6
            WHEN i.max_dpd = 0 THEN 1
            WHEN i.max_dpd <= 30 THEN 2
            WHEN i.max_dpd <= 60 THEN 3
            WHEN i.max_dpd <= 90 THEN 4
            ELSE 5
        END AS dpd_bucket_sort,
        COALESCE(i.late_installment_cnt, 0) AS late_installment_cnt,
        COALESCE(i.underpayment_cnt, 0) AS underpayment_cnt,
        CASE WHEN i.SK_ID_CURR IS NULL THEN NULL ELSE COALESCE(st.max_late_streak, 0) END AS max_late_streak,
        CASE
            WHEN i.SK_ID_CURR IS NULL THEN 'Taksit Gecmisi Yok'
            WHEN st.max_late_streak IS NULL THEN '0 (Hic Gecikmedi)'
            WHEN st.max_late_streak = 1 THEN '1 (Tekil Gecikme)'
            WHEN st.max_late_streak <= 3 THEN '2-3 Ardisik Gecikme'
            WHEN st.max_late_streak <= 6 THEN '4-6 Ardisik Gecikme'
            ELSE '7+ Ardisik Gecikme'
        END AS late_streak_band,
        CASE
            WHEN i.SK_ID_CURR IS NULL THEN 6
            WHEN st.max_late_streak IS NULL THEN 1
            WHEN st.max_late_streak = 1 THEN 2
            WHEN st.max_late_streak <= 3 THEN 3
            WHEN st.max_late_streak <= 6 THEN 4
            ELSE 5
        END AS late_streak_sort,

        CASE WHEN cc.SK_ID_CURR IS NOT NULL THEN 1 ELSE 0 END AS has_active_cc_hist,
        ROUND(cc.avg_cc_utilization, 4) AS avg_cc_utilization,
        ROUND(cc.last_6m_cc_utilization, 4) AS last_6m_cc_utilization,
        CASE
            WHEN cc.SK_ID_CURR IS NULL THEN 'Kredi Karti Gecmisi Yok'
            WHEN cc.avg_cc_utilization = 0 THEN '0% (Karti Kullanmamis)'
            WHEN cc.avg_cc_utilization <= 0.30 THEN '1% - 30% (Dusuk)'
            WHEN cc.avg_cc_utilization <= 0.60 THEN '31% - 60% (Orta)'
            WHEN cc.avg_cc_utilization <= 0.85 THEN '61% - 85% (Yuksek)'
            ELSE '85%+ (Kritik / Limit Sinirinda)'
        END AS cc_util_band,
        CASE
            WHEN cc.SK_ID_CURR IS NULL THEN 6
            WHEN cc.avg_cc_utilization = 0 THEN 1
            WHEN cc.avg_cc_utilization <= 0.30 THEN 2
            WHEN cc.avg_cc_utilization <= 0.60 THEN 3
            WHEN cc.avg_cc_utilization <= 0.85 THEN 4
            ELSE 5
        END AS cc_util_sort,

        CASE WHEN b.SK_ID_CURR IS NOT NULL THEN 1 ELSE 0 END AS has_bureau_hist,
        COALESCE(b.bureau_active_cnt, 0) AS bureau_active_cnt,
        COALESCE(b.bureau_active_debt, 0) AS bureau_active_debt,
        CASE WHEN b.SK_ID_CURR IS NULL THEN NULL ELSE ROUND(b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0), 4) END AS bureau_debt_to_income,
        CASE
            WHEN b.SK_ID_CURR IS NULL THEN 'Dis Buro Kaydi Yok'
            WHEN b.bureau_active_debt = 0 THEN '0x (Aktif Dis Borc Yok)'
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 1 THEN '0 - 1x Gelir (Dusuk)'
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 3 THEN '1 - 3x Gelir (Orta)'
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 6 THEN '3 - 6x Gelir (Yuksek)'
            ELSE '6x+ Gelir (Asiri Borclu)'
        END AS bureau_debt_band,
        CASE
            WHEN b.SK_ID_CURR IS NULL THEN 6
            WHEN b.bureau_active_debt = 0 THEN 1
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 1 THEN 2
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 3 THEN 3
            WHEN (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) <= 6 THEN 4
            ELSE 5
        END AS bureau_debt_sort,
        COALESCE(b.bureau_has_overdue, 0) AS bureau_has_overdue,

        CASE WHEN p.SK_ID_CURR IS NOT NULL THEN 1 ELSE 0 END AS has_prev_app_hist,
        COALESCE(p.prev_app_cnt, 0) AS prev_app_cnt,
        COALESCE(p.prev_approved_cnt, 0) AS prev_approved_cnt,
        COALESCE(p.prev_refused_cnt, 0) AS prev_refused_cnt,
        ROUND(p.prev_refusal_rate, 4) AS prev_refusal_rate,
        CASE
            WHEN p.SK_ID_CURR IS NULL THEN 'Gecmis Basvuru Yok'
            WHEN p.prev_refusal_rate = 0 THEN '0% (Hic Reddedilmedi)'
            WHEN p.prev_refusal_rate <= 0.25 THEN '1% - 25% (Dusuk Ret)'
            WHEN p.prev_refusal_rate <= 0.50 THEN '25% - 50% (Orta Ret)'
            ELSE '50%+ (Yuksek Ret)'
        END AS prev_refusal_band,
        CASE
            WHEN p.SK_ID_CURR IS NULL THEN 5
            WHEN p.prev_refusal_rate = 0 THEN 1
            WHEN p.prev_refusal_rate <= 0.25 THEN 2
            WHEN p.prev_refusal_rate <= 0.50 THEN 3
            ELSE 4
        END AS prev_refusal_sort,

        -- Transparent Risk Flags (5 validated signals from Modules 1-4)
        (
            CASE WHEN FLOOR(ABS(a.DAYS_BIRTH) / 365.25) < 35 THEN 1 ELSE 0 END
          + CASE WHEN COALESCE(i.max_dpd, 0) > 30 OR COALESCE(st.max_late_streak, 0) >= 4 THEN 1 ELSE 0 END
          + CASE WHEN COALESCE(cc.avg_cc_utilization, 0) > 0.60 THEN 1 ELSE 0 END
          + CASE WHEN b.SK_ID_CURR IS NULL OR (b.bureau_active_debt / NULLIF(a.AMT_INCOME_TOTAL, 0)) > 3 THEN 1 ELSE 0 END
          + CASE WHEN COALESCE(p.prev_refusal_rate, 0) > 0.25 THEN 1 ELSE 0 END
        ) AS risk_flag_count
    FROM hc_staging.application_train a
    JOIN dim_credit_type ct
        ON a.NAME_CONTRACT_TYPE = ct.credit_type_name
    LEFT JOIN tmp_inst_summary i
        ON a.SK_ID_CURR = i.SK_ID_CURR
    LEFT JOIN tmp_inst_streaks st
        ON a.SK_ID_CURR = st.SK_ID_CURR
    LEFT JOIN tmp_cc_summary cc
        ON a.SK_ID_CURR = cc.SK_ID_CURR
    LEFT JOIN tmp_bureau_summary b
        ON a.SK_ID_CURR = b.SK_ID_CURR
    LEFT JOIN tmp_prev_summary p
        ON a.SK_ID_CURR = p.SK_ID_CURR
)
SELECT
    j.*,
    CASE
        WHEN j.risk_flag_count = 0 THEN 'Low Risk'
        WHEN j.risk_flag_count = 1 THEN 'Medium Risk'
        ELSE 'High Risk'
    END AS risk_segment,
    CASE
        WHEN j.risk_flag_count = 0 THEN 1
        WHEN j.risk_flag_count = 1 THEN 2
        ELSE 3
    END AS risk_segment_sort
FROM joined j;

DROP TEMPORARY TABLE IF EXISTS tmp_inst_summary;
DROP TEMPORARY TABLE IF EXISTS tmp_inst_streaks;
DROP TEMPORARY TABLE IF EXISTS tmp_cc_summary;
DROP TEMPORARY TABLE IF EXISTS tmp_bureau_summary;
DROP TEMPORARY TABLE IF EXISTS tmp_prev_summary;

-- ============================================================================
-- 6. POPULATE fact_installments_monthly (Monthly Grain for Fast Power BI)
-- ============================================================================
INSERT INTO fact_installments_monthly (
    sk_id_curr, due_month_key, dpd_bucket_id,
    installment_cnt, late_cnt, underpayment_cnt,
    total_amt_instalment, total_amt_payment, avg_dpd_days, max_dpd_days
)
WITH inst_calc AS (
    SELECT
        SK_ID_CURR,
        CAST(
            DATE_FORMAT(
                DATE_ADD('2025-12-31', INTERVAL CAST(DAYS_INSTALMENT AS SIGNED) DAY),
                '%Y%m01'
            ) AS UNSIGNED
        ) AS due_month_key,
        CASE
            WHEN DAYS_ENTRY_PAYMENT > DAYS_INSTALMENT
            THEN CAST(DAYS_ENTRY_PAYMENT - DAYS_INSTALMENT AS SIGNED)
            ELSE 0
        END AS dpd_days,
        AMT_INSTALMENT,
        COALESCE(AMT_PAYMENT, 0) AS amt_payment,
        CASE WHEN AMT_PAYMENT < AMT_INSTALMENT THEN 1 ELSE 0 END AS is_underpaid
    FROM hc_staging.installments_payments
)
SELECT
    SK_ID_CURR,
    due_month_key,
    CASE
        WHEN dpd_days = 0 THEN 0
        WHEN dpd_days <= 30 THEN 1
        WHEN dpd_days <= 60 THEN 2
        WHEN dpd_days <= 90 THEN 3
        ELSE 4
    END AS dpd_bucket_id,
    COUNT(*) AS installment_cnt,
    SUM(CASE WHEN dpd_days > 0 THEN 1 ELSE 0 END) AS late_cnt,
    SUM(is_underpaid) AS underpayment_cnt,
    ROUND(SUM(AMT_INSTALMENT), 2) AS total_amt_instalment,
    ROUND(SUM(amt_payment), 2) AS total_amt_payment,
    ROUND(AVG(dpd_days), 2) AS avg_dpd_days,
    MAX(dpd_days) AS max_dpd_days
FROM inst_calc
GROUP BY SK_ID_CURR, due_month_key, dpd_bucket_id;

-- ============================================================================
-- 7. POPULATE fact_cc_rollrate (Consecutive Month Transitions — ~609K rows)
-- ============================================================================
INSERT INTO fact_cc_rollrate (
    sk_id_prev, month_date_key, sk_id_curr,
    amt_balance, amt_credit_limit, utilization_rate, sk_dpd,
    prev_dpd_bucket_id, prev_dpd_bucket_label,
    curr_dpd_bucket_id, curr_dpd_bucket_label, transition_type
)
WITH cc_base AS (
    SELECT
        SK_ID_PREV,
        SK_ID_CURR,
        MONTHS_BALANCE,
        CAST(
            DATE_FORMAT(
                DATE_ADD('2025-12-31', INTERVAL MONTHS_BALANCE MONTH),
                '%Y%m01'
            ) AS UNSIGNED
        ) AS month_date_key,
        ROUND(COALESCE(AMT_BALANCE, 0), 2) AS amt_balance,
        ROUND(COALESCE(AMT_CREDIT_LIMIT_ACTUAL, 0), 2) AS amt_credit_limit,
        CASE
            WHEN AMT_CREDIT_LIMIT_ACTUAL > 0
            THEN ROUND(GREATEST(COALESCE(AMT_BALANCE, 0), 0) / AMT_CREDIT_LIMIT_ACTUAL, 4)
            ELSE NULL
        END AS utilization_rate,
        COALESCE(SK_DPD, 0) AS sk_dpd,
        CASE
            WHEN COALESCE(SK_DPD, 0) = 0 THEN 0
            WHEN SK_DPD <= 30 THEN 1
            WHEN SK_DPD <= 60 THEN 2
            WHEN SK_DPD <= 90 THEN 3
            ELSE 4
        END AS curr_dpd_bucket_id
    FROM hc_staging.credit_card_balance
),
cc_lag AS (
    SELECT
        c.*,
        LAG(MONTHS_BALANCE) OVER w AS prev_month,
        LAG(curr_dpd_bucket_id) OVER w AS prev_dpd_bucket_id
    FROM cc_base c
    WINDOW w AS (PARTITION BY SK_ID_PREV ORDER BY MONTHS_BALANCE ASC)
)
SELECT
    l.SK_ID_PREV,
    l.month_date_key,
    l.SK_ID_CURR,
    l.amt_balance,
    l.amt_credit_limit,
    l.utilization_rate,
    l.sk_dpd,
    l.prev_dpd_bucket_id,
    pb.dpd_bucket_label AS prev_dpd_bucket_label,
    l.curr_dpd_bucket_id,
    cb.dpd_bucket_label AS curr_dpd_bucket_label,
    CASE
        WHEN l.curr_dpd_bucket_id < l.prev_dpd_bucket_id THEN 'Cure'
        WHEN l.curr_dpd_bucket_id = l.prev_dpd_bucket_id THEN 'Stable'
        ELSE 'Roll-Forward'
    END AS transition_type
FROM cc_lag l
JOIN dim_dpd_bucket pb ON l.prev_dpd_bucket_id = pb.dpd_bucket_id
JOIN dim_dpd_bucket cb ON l.curr_dpd_bucket_id = cb.dpd_bucket_id
WHERE l.prev_month IS NOT NULL
  AND (l.MONTHS_BALANCE - l.prev_month) = 1;

-- ============================================================================
-- Home Credit Default Risk — Gold Layer Star Schema DDL (hc_gold)
-- 4 Conformed Dimensions + 3 Core Fact Tables (Power BI Ready)
-- Reference Date for relative days/months: 2025-12-31
-- ============================================================================

CREATE DATABASE IF NOT EXISTS hc_gold
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE hc_gold;

-- Drop facts before dimensions to respect logical dependency order
DROP TABLE IF EXISTS fact_cc_rollrate;
DROP TABLE IF EXISTS fact_installments_monthly;
DROP TABLE IF EXISTS fact_applications;
DROP TABLE IF EXISTS dim_customer;
DROP TABLE IF EXISTS dim_dpd_bucket;
DROP TABLE IF EXISTS dim_credit_type;
DROP TABLE IF EXISTS dim_date;

-- ============================================================================
-- 1. DIMENSIONS
-- ============================================================================

CREATE TABLE dim_date (
    date_key        INT         NOT NULL PRIMARY KEY, -- YYYYMMDD
    full_date       DATE        NOT NULL UNIQUE,
    `year`          SMALLINT    NOT NULL,
    `quarter`       TINYINT     NOT NULL,
    quarter_label   VARCHAR(10) NOT NULL,             -- e.g. 2025-Q4
    `month`         TINYINT     NOT NULL,
    month_name      VARCHAR(15) NOT NULL,
    `year_month`    CHAR(7)     NOT NULL,             -- YYYY-MM
    month_start_key INT         NOT NULL,             -- YYYYMM01
    INDEX idx_dim_date_ym (`year_month`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE dim_credit_type (
    credit_type_id   TINYINT     NOT NULL AUTO_INCREMENT PRIMARY KEY,
    credit_type_name VARCHAR(32) NOT NULL UNIQUE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE dim_dpd_bucket (
    dpd_bucket_id    TINYINT     NOT NULL PRIMARY KEY,
    dpd_bucket_label VARCHAR(16) NOT NULL UNIQUE,
    sort_order       TINYINT     NOT NULL,
    is_delinquent    TINYINT     NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE dim_customer (
    sk_id_curr           INT         NOT NULL PRIMARY KEY,
    code_gender          VARCHAR(8)  NULL,
    age_years            TINYINT     NOT NULL,
    age_band             VARCHAR(16) NOT NULL,
    age_band_sort        TINYINT     NOT NULL,
    employment_years     DECIMAL(5,2) NULL,
    is_employed_anomaly  TINYINT     NOT NULL,
    employment_band      VARCHAR(36) NOT NULL,
    employment_band_sort TINYINT     NOT NULL,
    name_income_type     VARCHAR(32) NULL,
    name_education_type  VARCHAR(48) NULL,
    name_family_status   VARCHAR(32) NULL,
    name_housing_type    VARCHAR(32) NULL,
    occupation_type      VARCHAR(36) NOT NULL,
    region_rating_client TINYINT     NULL,
    cnt_children         TINYINT     NULL,
    flag_own_car         CHAR(1)     NULL,
    flag_own_realty      CHAR(1)     NULL,
    INDEX idx_cust_age (age_band_sort),
    INDEX idx_cust_emp (employment_band_sort)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ============================================================================
-- 2. CORE FACT TABLES (3 Main Facts for Power BI Star Schema)
-- ============================================================================

CREATE TABLE fact_applications (
    sk_id_curr             INT           NOT NULL PRIMARY KEY,
    credit_type_id         TINYINT       NOT NULL,
    target                 TINYINT       NOT NULL,
    amt_income_total       DECIMAL(14,2) NOT NULL,
    amt_credit             DECIMAL(14,2) NOT NULL,
    amt_annuity            DECIMAL(14,2) NULL,
    amt_goods_price        DECIMAL(14,2) NULL,
    credit_to_income       DECIMAL(10,4) NULL,
    annuity_to_income      DECIMAL(10,4) NULL,
    ltv_ratio              DECIMAL(10,4) NULL,
    ext_source_2           DECIMAL(10,6) NULL,
    ext_source_3           DECIMAL(10,6) NULL,

    -- Installments Risk Summary (Modules 2.1 & 2.2)
    has_installment_hist   TINYINT       NOT NULL,
    total_installments     INT           NOT NULL,
    max_dpd                INT           NULL,
    dpd_bucket_label       VARCHAR(24)   NOT NULL,
    dpd_bucket_sort        TINYINT       NOT NULL,
    late_installment_cnt   INT           NOT NULL,
    underpayment_cnt       INT           NOT NULL,
    max_late_streak        INT           NULL,
    late_streak_band       VARCHAR(28)   NOT NULL,
    late_streak_sort       TINYINT       NOT NULL,

    -- Credit Card Utilization Summary (Module 3.1)
    has_active_cc_hist     TINYINT       NOT NULL,
    avg_cc_utilization     DECIMAL(10,4) NULL,
    last_6m_cc_utilization DECIMAL(10,4) NULL,
    cc_util_band           VARCHAR(36)   NOT NULL,
    cc_util_sort           TINYINT       NOT NULL,

    -- External Bureau Summary (Module 4.1)
    has_bureau_hist        TINYINT       NOT NULL,
    bureau_active_cnt      INT           NOT NULL,
    bureau_active_debt     DECIMAL(16,2) NOT NULL,
    bureau_debt_to_income  DECIMAL(12,4) NULL,
    bureau_debt_band       VARCHAR(32)   NOT NULL,
    bureau_debt_sort       TINYINT       NOT NULL,
    bureau_has_overdue     TINYINT       NOT NULL,

    -- Previous Application Summary (Module 4.2)
    has_prev_app_hist      TINYINT       NOT NULL,
    prev_app_cnt           INT           NOT NULL,
    prev_approved_cnt      INT           NOT NULL,
    prev_refused_cnt       INT           NOT NULL,
    prev_refusal_rate      DECIMAL(10,4) NULL,
    prev_refusal_band      VARCHAR(28)   NOT NULL,
    prev_refusal_sort      TINYINT       NOT NULL,

    -- Composite Transparent Risk Tier (Rule-Based)
    risk_flag_count        TINYINT       NOT NULL,
    risk_segment           VARCHAR(16)   NOT NULL,
    risk_segment_sort      TINYINT       NOT NULL,

    INDEX idx_fact_app_credit_type (credit_type_id),
    INDEX idx_fact_app_target (target),
    INDEX idx_fact_app_risk_seg (risk_segment_sort)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE fact_installments_monthly (
    sk_id_curr           INT           NOT NULL,
    due_month_key        INT           NOT NULL, -- FK -> dim_date (YYYYMM01)
    dpd_bucket_id        TINYINT       NOT NULL, -- FK -> dim_dpd_bucket (0..4)
    installment_cnt      INT           NOT NULL,
    late_cnt             INT           NOT NULL,
    underpayment_cnt     INT           NOT NULL,
    total_amt_instalment DECIMAL(14,2) NOT NULL,
    total_amt_payment    DECIMAL(14,2) NOT NULL,
    avg_dpd_days         DECIMAL(8,2)  NOT NULL,
    max_dpd_days         INT           NOT NULL,
    PRIMARY KEY (sk_id_curr, due_month_key, dpd_bucket_id),
    INDEX idx_inst_m_date (due_month_key),
    INDEX idx_inst_m_dpd (dpd_bucket_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE fact_cc_rollrate (
    sk_id_prev            INT           NOT NULL,
    month_date_key        INT           NOT NULL, -- FK -> dim_date (YYYYMM01)
    sk_id_curr            INT           NOT NULL, -- FK -> dim_customer
    amt_balance           DECIMAL(14,2) NOT NULL,
    amt_credit_limit      DECIMAL(14,2) NOT NULL,
    utilization_rate      DECIMAL(10,4) NULL,
    sk_dpd                INT           NOT NULL,
    prev_dpd_bucket_id    TINYINT       NOT NULL,
    prev_dpd_bucket_label VARCHAR(16)   NOT NULL,
    curr_dpd_bucket_id    TINYINT       NOT NULL, -- FK -> dim_dpd_bucket
    curr_dpd_bucket_label VARCHAR(16)   NOT NULL,
    transition_type       VARCHAR(16)   NOT NULL, -- Cure / Stable / Roll-Forward
    PRIMARY KEY (sk_id_prev, month_date_key),
    INDEX idx_cc_rr_curr (sk_id_curr),
    INDEX idx_cc_rr_date (month_date_key),
    INDEX idx_cc_rr_buckets (prev_dpd_bucket_id, curr_dpd_bucket_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

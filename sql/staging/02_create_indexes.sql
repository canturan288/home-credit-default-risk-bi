-- ============================================================================
-- Home Credit Default Risk — Staging Layer Indexes (hc_staging)
-- Run AFTER LOAD DATA LOCAL INFILE for fast bulk loading.
-- ============================================================================

USE hc_staging;

-- 1. application_train (60,000 rows — 1 row per customer)
ALTER TABLE application_train
    ADD PRIMARY KEY (SK_ID_CURR),
    ADD INDEX idx_app_target (TARGET),
    ADD INDEX idx_app_contract (NAME_CONTRACT_TYPE);

-- 2. installments_payments (~2.26M rows)
-- Composite indexes tailored for DPD, payment behavior, and Gaps & Islands Window Functions
ALTER TABLE installments_payments
    ADD INDEX idx_inst_curr (SK_ID_CURR),
    ADD INDEX idx_inst_prev_num (SK_ID_PREV, NUM_INSTALMENT_NUMBER),
    ADD INDEX idx_inst_curr_days (SK_ID_CURR, DAYS_INSTALMENT);

-- 3. credit_card_balance (~626K rows)
-- Composite indexes tailored for Roll-Rate (LAG by MONTHS_BALANCE) and utilization trends
ALTER TABLE credit_card_balance
    ADD INDEX idx_cc_curr (SK_ID_CURR),
    ADD INDEX idx_cc_prev_month (SK_ID_PREV, MONTHS_BALANCE),
    ADD INDEX idx_cc_curr_month (SK_ID_CURR, MONTHS_BALANCE);

-- 4. bureau (~284K rows)
ALTER TABLE bureau
    ADD PRIMARY KEY (SK_ID_BUREAU),
    ADD INDEX idx_bureau_curr (SK_ID_CURR),
    ADD INDEX idx_bureau_curr_active (SK_ID_CURR, CREDIT_ACTIVE);

-- 5. previous_application (~276K rows)
ALTER TABLE previous_application
    ADD PRIMARY KEY (SK_ID_PREV),
    ADD INDEX idx_prev_curr (SK_ID_CURR),
    ADD INDEX idx_prev_curr_status (SK_ID_CURR, NAME_CONTRACT_STATUS);

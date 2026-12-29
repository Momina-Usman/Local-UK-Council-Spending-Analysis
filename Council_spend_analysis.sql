# Step 1: Schema, Staging & Final Table Design


CREATE DATABASE council_spend_dw
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE council_spend_dw;

-- 1. Load Audit Table (Tracks every ETL run and reconciliation metrics)


CREATE TABLE  etl_load_audit (
    run_id INT AUTO_INCREMENT PRIMARY KEY,
    source_filename VARCHAR(255) NOT NULL,
    load_mode ENUM('FULL_REFRESH', 'INCREMENTAL') NOT NULL DEFAULT 'FULL_REFRESH',
    start_timestamp DATETIME NOT NULL,
    end_timestamp DATETIME NULL,
    python_input_count INT NOT NULL,
    python_accepted_count INT NOT NULL,
    python_rejected_count INT NOT NULL,
    python_review_count INT NOT NULL,
    staged_count INT NULL,
    final_promoted_count INT NULL,
    python_recorded_spend DECIMAL(15, 2) NOT NULL,
    sql_recorded_spend DECIMAL(15, 2) NULL,
    status ENUM('RUNNING', 'VALIDATED', 'FAILED_VALIDATION', 'COMPLETED') NOT NULL DEFAULT 'RUNNING',
    error_message TEXT NULL
);


-- 2. Validation Evidence Table (Stores pre-promotion check results)

CREATE TABLE  etl_validation_evidence (
    check_id INT AUTO_INCREMENT PRIMARY KEY,
    run_id INT NOT NULL,
    check_name VARCHAR(100) NOT NULL,
    failed_row_count INT NOT NULL,
    check_status ENUM('PASS', 'FAIL') NOT NULL,
    checked_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (run_id) REFERENCES etl_load_audit(run_id)
);


-- 3. Staging Table (Loose constraints so bad data can be inspected before failing)
DROP TABLE IF EXISTS stg_council_spend;
CREATE TABLE stg_council_spend (
    transaction_id VARCHAR(20),
    transaction_date DATE,
    council_name VARCHAR(100),
    department VARCHAR(100),
    spend_category VARCHAR(100),
    supplier_name VARCHAR(150),
    description VARCHAR(255),
    actual_spend_gbp DECIMAL(15, 2),
    budget_amount_gbp DECIMAL(15, 2),
    spend_type VARCHAR(50),
    payment_status VARCHAR(50),
    procurement_method VARCHAR(100),
    funding_source VARCHAR(100),
    currency VARCHAR(10),
    source_row_number INT,
	missing_supplier_flag TINYINT,
    payment_status_raw VARCHAR(50),
    Is_Recorded TINYINT,
    recorded_spend DECIMAL(15, 2),
    paid_spend DECIMAL(15, 2),
    pending_spend DECIMAL(15, 2),
    under_review_value DECIMAL(15, 2),
    cancelled_value DECIMAL(15, 2),
    Variance_GBP DECIMAL(15, 2),
    Variance_Pct DECIMAL(10, 4),
    Supplier_Share_Of_Council_Pct DECIMAL(10, 4)
);


-- 4. Optional Descriptive Dimensions
CREATE TABLE IF NOT EXISTS dim_council (
    council_id INT AUTO_INCREMENT PRIMARY KEY,
    council_name VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS dim_department (
    department_id INT AUTO_INCREMENT PRIMARY KEY,
    department_name VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS dim_supplier (
    supplier_id INT AUTO_INCREMENT PRIMARY KEY,
    supplier_name VARCHAR(150) NOT NULL UNIQUE,
    is_missing_placeholder TINYINT(1) NOT NULL DEFAULT 0
);


-- 5. Final Fact Table (Strict PK, NOT NULL, and CHECK constraints)

DROP TABLE IF EXISTS fact_council_spend;
CREATE TABLE fact_council_spend (
    transaction_id VARCHAR(20) PRIMARY KEY,
    transaction_date DATE NOT NULL,
    council_name VARCHAR(100) NOT NULL,
    department VARCHAR(100) NOT NULL,
    spend_category VARCHAR(100) NOT NULL,
    supplier_name VARCHAR(150) NOT NULL,
    description VARCHAR(255) NOT NULL,
    actual_spend_gbp DECIMAL(15, 2) NOT NULL,
    budget_amount_gbp DECIMAL(15, 2) NOT NULL,
    spend_type ENUM('Capital', 'Revenue') NOT NULL,
    payment_status VARCHAR(20) NOT NULL,
    procurement_method VARCHAR(100) NOT NULL,
    funding_source VARCHAR(100) NOT NULL,
    currency CHAR(3) NOT NULL,
    source_row_number INT NOT NULL,
	missing_supplier_flag TINYINT(1) NOT NULL,
    is_recorded TINYINT(1) NOT NULL,
    recorded_spend DECIMAL(15, 2) NOT NULL,
    paid_spend DECIMAL(15, 2) NOT NULL,
    pending_spend DECIMAL(15, 2) NOT NULL,
    under_review_value DECIMAL(15, 2) NOT NULL,
    cancelled_value DECIMAL(15, 2) NOT NULL,
    variance_gbp DECIMAL(15, 2) NOT NULL,
    variance_pct DECIMAL(10, 4) NULL,
    supplier_share_of_council_pct DECIMAL(10, 4) NULL,
    loaded_run_id INT NOT NULL,
    
        -- Business & Integrity Constraints
        
    CONSTRAINT chk_currency_gbp CHECK (currency = 'GBP'),
    CONSTRAINT chk_payment_status CHECK (
        payment_status IN ('Paid', 'Approved', 'Pending', 'Under Review', 'Cancelled')
    ),
    CONSTRAINT chk_non_negative_spend CHECK (actual_spend_gbp >= 0),
    CONSTRAINT chk_recorded_flag CHECK (is_recorded IN (0, 1)),
    CONSTRAINT fk_audit_run FOREIGN KEY (loaded_run_id) REFERENCES etl_load_audit(run_id)
);
    
    
    show tables;


SHOW VARIABLES LIKE 'secure_file_priv';
    
TRUNCATE TABLE stg_council_spend;

LOAD DATA LOCAL INFILE 

INTO TABLE stg_council_spend
FIELDS TERMINATED BY ',' 
ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 ROWS
(
    transaction_id, transaction_date, council_name, department, spend_category,
    supplier_name, description, actual_spend_gbp, budget_amount_gbp, spend_type,
    payment_status, procurement_method, funding_source, currency, source_row_number,
    missing_supplier_flag, payment_status_raw, Is_Recorded, recorded_spend,
    paid_spend, pending_spend, under_review_value, cancelled_value,
    Variance_GBP, @v_pct, @s_pct
)
SET 
    Variance_Pct = NULLIF(@v_pct, ''),
    Supplier_Share_Of_Council_Pct = NULLIF(@s_pct, '');
    
SELECT * FROM stg_council_spend  ;
SELECT COUNT(*) FROM stg_council_spend;

-- Step 3 Next, create and execute the Controlled Promotion Stored Procedure.
-- It logs all validation evidence, blocks promotion if any rule fails, and promotes inside a single atomic
-- transaction:


-- Execute the Load & Inspect Audit Evidence:

-- Pass the exact counts and spend sum output by Python's quality_summary.csv
CALL sp_validate_and_promote_spend(
    'accepted_council_spend.csv',
    50000, -- python_input_count
    49570, -- python_accepted_count
    180,   -- python_rejected_count
    250,   -- python_review_count
     494674327.33  -- python_recorded_spend 
);

SHOW PROCEDURE STATUS WHERE Db = 'council_spend_dw';

-- Verify Audit & Validation Logs
SELECT * FROM etl_load_audit;
SELECT * FROM etl_validation_evidence;



-- Analytical Views (Views 1 to 4)

-- View 1: The “Spend vs Budget” Variance Register

-- Applies the status inclusion flag (is_recorded = 1) to every metric so Cancelled transactions are excluded 
-- from both actuals and budgets.

CREATE OR REPLACE VIEW vw_spend_vs_budget_register AS
SELECT
    council_name,
    department,
    spend_category,
    SUM(CASE WHEN is_recorded = 1 THEN 1 ELSE 0 END) AS recorded_transaction_count,
    SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp ELSE 0 END) AS recorded_spend_gbp,
    SUM(CASE WHEN is_recorded = 1 THEN budget_amount_gbp ELSE 0 END) AS recorded_budget_gbp,
    SUM(CASE WHEN is_recorded = 1 THEN (actual_spend_gbp - budget_amount_gbp) ELSE 0 END) AS variance_gbp,
    ROUND(
        (
            SUM(CASE WHEN is_recorded = 1 THEN (actual_spend_gbp - budget_amount_gbp) ELSE 0 END)
            / NULLIF(SUM(CASE WHEN is_recorded = 1 THEN budget_amount_gbp ELSE 0 END), 0)
        ) * 100,
        2
    ) AS variance_pct,
    ABS(SUM(CASE WHEN is_recorded = 1 THEN (actual_spend_gbp - budget_amount_gbp) ELSE 0 END)) AS abs_variance_gbp
FROM fact_council_spend
GROUP BY
    council_name,
    department,
    spend_category;
    
    
    
-- View 2: The Monthly Spend Movement View

-- Truncates transaction_date to YYYY-MM-01 and uses conditional aggregation for Recorded, Paid, and Pending spend.


CREATE  OR REPLACE VIEW vw_monthly_spend_movement AS
SELECT
    DATE_FORMAT(transaction_date, '%Y-%m-01') AS spend_month,
    council_name,
    department,
    spend_category,
    SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp ELSE 0 END) AS recorded_spend_gbp,
    SUM(CASE WHEN payment_status = 'Paid' THEN actual_spend_gbp ELSE 0 END) AS paid_spend_gbp,
    SUM(CASE WHEN payment_status IN ('Approved', 'Pending', 'Under Review') THEN actual_spend_gbp ELSE 0 END) AS pending_spend_gbp
FROM fact_council_spend
GROUP BY
    DATE_FORMAT(transaction_date, '%Y-%m-01'),
    council_name,
    department,
    spend_category;
    
    
-- View 3: The Supplier & Procurement Concentration View

-- Joins supplier/procurement/funding breakdowns against a council-level Recorded Spend subquery 
-- to calculate exact concentration shares, 'Not recorded' supplier share, and Direct Award share.

CREATE OR REPLACE VIEW vw_supplier_procurement_concentration AS
WITH council_totals AS (
    SELECT
        council_name,
        SUM(CASE WHEN is_recorded = 1 THEN actual_spend_gbp ELSE 0 END) AS council_recorded_spend_gbp,
        SUM(CASE WHEN is_recorded = 1 AND supplier_name = 'Not recorded' THEN actual_spend_gbp ELSE 0 END) AS council_not_recorded_supplier_spend_gbp,
        SUM(CASE WHEN is_recorded = 1 AND procurement_method = 'Direct Award' THEN actual_spend_gbp ELSE 0 END) AS council_direct_award_spend_gbp
    FROM fact_council_spend
    GROUP BY council_name
)
SELECT
    f.council_name,
    f.supplier_name,
    f.procurement_method,
    f.funding_source,
    SUM(CASE WHEN f.is_recorded = 1 THEN f.actual_spend_gbp ELSE 0 END) AS segment_recorded_spend_gbp,
    ct.council_recorded_spend_gbp,
    ROUND(
        (SUM(CASE WHEN f.is_recorded = 1 THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(ct.council_recorded_spend_gbp, 0)) * 100,
        4
    ) AS segment_share_of_council_pct,
    ROUND(
        (ct.council_not_recorded_supplier_spend_gbp / NULLIF(ct.council_recorded_spend_gbp, 0)) * 100,
        2
    ) AS council_not_recorded_supplier_share_pct,
    ROUND(
        (ct.council_direct_award_spend_gbp / NULLIF(ct.council_recorded_spend_gbp, 0)) * 100,
        2
    ) AS council_direct_award_share_pct
FROM fact_council_spend f
JOIN council_totals ct
    ON f.council_name = ct.council_name
WHERE f.is_recorded = 1
GROUP BY
    f.council_name,
    f.supplier_name,
    f.procurement_method,
    f.funding_source,
    ct.council_recorded_spend_gbp,
    ct.council_not_recorded_supplier_spend_gbp,
    ct.council_direct_award_spend_gbp;



-- View 4: The Payment Status & Data Completeness View

-- Pivots all five payment statuses across columns by council, calculates missing supplier completeness %, 
-- and attaches the latest rejected and review row counts from etl_load_audit.

CREATE  OR REPLACE VIEW vw_payment_status_and_completeness AS
WITH latest_audit AS (
    SELECT
        python_rejected_count,
        python_review_count
    FROM etl_load_audit
    WHERE status = 'COMPLETED'
    ORDER BY run_id DESC
    LIMIT 1
)
SELECT
    f.council_name,
    COUNT(*) AS total_accepted_transactions,
    SUM(f.actual_spend_gbp) AS total_gross_value_gbp,

    -- Paid
    SUM(CASE WHEN f.payment_status = 'Paid' THEN 1 ELSE 0 END) AS paid_count,
    SUM(CASE WHEN f.payment_status = 'Paid' THEN f.actual_spend_gbp ELSE 0 END) AS paid_value_gbp,
    ROUND((SUM(CASE WHEN f.payment_status = 'Paid' THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(SUM(f.actual_spend_gbp), 0)) * 100, 2) AS paid_share_pct,

    -- Approved
    SUM(CASE WHEN f.payment_status = 'Approved' THEN 1 ELSE 0 END) AS approved_count,
    SUM(CASE WHEN f.payment_status = 'Approved' THEN f.actual_spend_gbp ELSE 0 END) AS approved_value_gbp,
    ROUND((SUM(CASE WHEN f.payment_status = 'Approved' THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(SUM(f.actual_spend_gbp), 0)) * 100, 2) AS approved_share_pct,

    -- Pending
    SUM(CASE WHEN f.payment_status = 'Pending' THEN 1 ELSE 0 END) AS pending_count,
    SUM(CASE WHEN f.payment_status = 'Pending' THEN f.actual_spend_gbp ELSE 0 END) AS pending_value_gbp,
    ROUND((SUM(CASE WHEN f.payment_status = 'Pending' THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(SUM(f.actual_spend_gbp), 0)) * 100, 2) AS pending_share_pct,

    -- Under Review
    SUM(CASE WHEN f.payment_status = 'Under Review' THEN 1 ELSE 0 END) AS under_review_count,
    SUM(CASE WHEN f.payment_status = 'Under Review' THEN f.actual_spend_gbp ELSE 0 END) AS under_review_value_gbp,
    ROUND((SUM(CASE WHEN f.payment_status = 'Under Review' THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(SUM(f.actual_spend_gbp), 0)) * 100, 2) AS under_review_share_pct,

    -- Cancelled
    SUM(CASE WHEN f.payment_status = 'Cancelled' THEN 1 ELSE 0 END) AS cancelled_count,
    SUM(CASE WHEN f.payment_status = 'Cancelled' THEN f.actual_spend_gbp ELSE 0 END) AS cancelled_value_gbp,
    ROUND((SUM(CASE WHEN f.payment_status = 'Cancelled' THEN f.actual_spend_gbp ELSE 0 END) / NULLIF(SUM(f.actual_spend_gbp), 0)) * 100, 2) AS cancelled_share_pct,

    -- Governance & Completeness Indicators
    SUM(f.missing_supplier_flag) AS missing_supplier_count,
    ROUND((SUM(f.missing_supplier_flag) / NULLIF(COUNT(*), 0)) * 100, 2) AS missing_supplier_pct,
    la.python_rejected_count AS pipeline_rejected_rows,
    la.python_review_count AS pipeline_review_rows
FROM fact_council_spend f
CROSS JOIN latest_audit la
GROUP BY
    f.council_name,
    la.python_rejected_count,
    la.python_review_count;
    
    
    -- Testing the views after python data is imported
    
    -- 
-- Testing View 1: Spend vs Budget Variance Register

-- Checks the top 10 council/department/category combinations with the largest absolute variance and verifies
-- that Cancelled rows are excluded.

-- Top 10 Largest Absolute Variances for Finance Director Review
SELECT 
    council_name,
    department,
    spend_category,
    recorded_transaction_count,
    recorded_spend_gbp,
    recorded_budget_gbp,
    variance_gbp,
    variance_pct
FROM vw_spend_vs_budget_register
ORDER BY abs_variance_gbp DESC
LIMIT 10;

-- Reconciliation Check: Total Recorded Spend across View 1 must match Python's Total_Recorded_Spend_GBP
SELECT 
    SUM(recorded_transaction_count) AS total_recorded_txns,
    ROUND(SUM(recorded_spend_gbp), 2) AS view1_total_recorded_spend
FROM vw_spend_vs_budget_register;


-- Testing View 2: Monthly Spend Movement View

-- Verifies monthly time-series aggregation, confirms no invalid dates (NULL or 0000-00-00) appear, and
-- checks that Paid + Pending = Recorded Spend.

-- Inspect Monthly Spend Movements
SELECT 
    spend_month,
    council_name,
    SUM(recorded_spend_gbp) AS monthly_recorded_gbp,
    SUM(paid_spend_gbp) AS monthly_paid_gbp,
    SUM(pending_spend_gbp) AS monthly_pending_gbp
FROM vw_monthly_spend_movement
GROUP BY spend_month, council_name
ORDER BY spend_month ASC, council_name ASC
LIMIT 15;

-- Reconciliation Check: Confirm zero invalid dates and Paid + Pending = Recorded
SELECT 
    COUNT(*) AS invalid_month_rows,
    ROUND(SUM(recorded_spend_gbp) - (SUM(paid_spend_gbp) + SUM(pending_spend_gbp)), 2) AS spend_split_diff
FROM vw_monthly_spend_movement
WHERE spend_month IS NULL OR spend_month = '0000-00-00';


-- Testing View 3: Supplier & Procurement Concentration View

-- Verifies supplier shares per council, 'Not recorded' supplier share, and 'Direct Award' procurement share.

-- Top Supplier & Procurement Segments by Council Share
SELECT 
    council_name,
    supplier_name,
    procurement_method,
    funding_source,
    segment_recorded_spend_gbp,
    segment_share_of_council_pct,
    council_not_recorded_supplier_share_pct,
    council_direct_award_share_pct
FROM vw_supplier_procurement_concentration
ORDER BY council_name ASC, segment_share_of_council_pct DESC
LIMIT 15;

-- Reconciliation Check: Segment shares per council should sum to ~100.00%
SELECT 
    council_name,
    ROUND(SUM(segment_share_of_council_pct), 2) AS total_share_pct
FROM vw_supplier_procurement_concentration
GROUP BY council_name;



-- Testing View 4: Payment Status & Data Completeness View

-- Verifies the full status breakdown by council, missing supplier completeness percentages, and the audit 
-- counts (180 rejected and 250 review rows).

-- Full Governance & Status Breakdown by Council
SELECT *
FROM vw_payment_status_and_completeness
ORDER BY council_name ASC;

-- Reconciliation Check: Accepted rows across all councils must equal 49,570
SELECT 
    SUM(total_accepted_transactions) AS total_accepted_rows,
    SUM(paid_count + approved_count + pending_count + under_review_count + cancelled_count) AS status_sum_rows,
    MAX(pipeline_rejected_rows) AS audit_rejected_rows,
    MAX(pipeline_review_rows) AS audit_review_rows
FROM vw_payment_status_and_completeness;



-- For power bi analysis summary
-- 1. Council Spend & Budget Variance Summary (Page 1 & 2)
SELECT 
    council_name,
    SUM(recorded_transaction_count) AS txns,
    ROUND(SUM(recorded_spend_gbp), 2) AS recorded_spend,
    ROUND(SUM(recorded_budget_gbp), 2) AS budget,
    ROUND(SUM(variance_gbp), 2) AS variance_gbp,
    ROUND((SUM(variance_gbp) / NULLIF(SUM(recorded_budget_gbp), 0)) * 100, 2) AS variance_pct
FROM vw_spend_vs_budget_register
GROUP BY council_name
ORDER BY ABS(SUM(variance_gbp)) DESC;


-- 2. Top 5 Department / Category Variances (Page 2)
SELECT 
    council_name, department, spend_category,
    recorded_transaction_count AS txns,
    recorded_spend_gbp, recorded_budget_gbp, variance_gbp, variance_pct
FROM vw_spend_vs_budget_register
ORDER BY abs_variance_gbp DESC
LIMIT 5;



-- 3. Supplier & Direct Award Concentration by Council (Page 3)
SELECT DISTINCT
    council_name,
    council_recorded_spend_gbp,
    council_not_recorded_supplier_share_pct,
    council_direct_award_share_pct
FROM vw_supplier_procurement_concentration
ORDER BY council_direct_award_share_pct DESC;


-- 4. Payment Status & Missing Supplier Completeness (Page 4)
SELECT 
    council_name,
    total_accepted_transactions,
    paid_share_pct,
    pending_share_pct,
    cancelled_share_pct,
    missing_supplier_pct
FROM vw_payment_status_and_completeness
ORDER BY missing_supplier_pct DESC;
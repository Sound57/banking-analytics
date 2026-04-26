-- ============================================================
-- BANKING ANALYTICS SYSTEM
-- File: 04_analytical_queries.sql
-- Description: Portfolio of advanced SQL queries
--              (interview-ready, resume-worthy)
-- ============================================================


-- ─────────────────────────────────────────────────────────────
-- Q1: Top 10 customers by total balance with percentile rank
-- Shows: window functions, CTEs, PERCENT_RANK
-- ─────────────────────────────────────────────────────────────
WITH customer_balances AS (
    SELECT
        c.customer_id,
        c.first_name || ' ' || c.last_name     AS customer_name,
        c.credit_score,
        b.region,
        SUM(a.balance)                          AS total_balance
    FROM customers c
    JOIN accounts a  ON c.customer_id = a.customer_id
    JOIN branches b  ON c.branch_id   = b.branch_id
    WHERE a.status = 'Active'
    GROUP BY c.customer_id, customer_name, c.credit_score, b.region
)
SELECT
    customer_name,
    credit_score,
    region,
    total_balance,
    RANK()         OVER (ORDER BY total_balance DESC)   AS overall_rank,
    RANK()         OVER (PARTITION BY region ORDER BY total_balance DESC) AS region_rank,
    ROUND((PERCENT_RANK() OVER (ORDER BY total_balance) * 100)::NUMERIC, 1) AS percentile
FROM customer_balances
ORDER BY total_balance DESC
LIMIT 10;


-- ─────────────────────────────────────────────────────────────
-- Q2: Month-over-month transaction trend with growth rate
-- Shows: LAG, DATE_TRUNC, conditional aggregation
-- ─────────────────────────────────────────────────────────────
WITH monthly_txns AS (
    SELECT
        DATE_TRUNC('month', transaction_date)   AS month,
        COUNT(*)                                AS txn_count,
        SUM(amount)                             AS total_volume,
        SUM(CASE WHEN transaction_type='Credit' THEN amount ELSE 0 END) AS credits,
        SUM(CASE WHEN transaction_type='Debit'  THEN amount ELSE 0 END) AS debits,
        COUNT(CASE WHEN is_flagged THEN 1 END)  AS fraud_flags
    FROM transactions
    GROUP BY DATE_TRUNC('month', transaction_date)
)
SELECT
    TO_CHAR(month, 'Mon YYYY')                  AS month_label,
    txn_count,
    ROUND(total_volume / 1000000, 2)            AS volume_millions,
    ROUND(credits / 1000000, 2)                 AS credits_millions,
    ROUND(debits / 1000000, 2)                  AS debits_millions,
    fraud_flags,
    ROUND(
        (total_volume - LAG(total_volume) OVER (ORDER BY month))
        / NULLIF(LAG(total_volume) OVER (ORDER BY month), 0) * 100
    , 2)                                        AS mom_growth_pct,
    SUM(total_volume) OVER (ORDER BY month)     AS running_total
FROM monthly_txns
ORDER BY month;


-- ─────────────────────────────────────────────────────────────
-- Q3: NPA analysis — loans at risk with aging breakdown
-- Shows: CASE buckets, DATEDIFF, JOIN with aggregation
-- ─────────────────────────────────────────────────────────────
SELECT
    b.region,
    l.loan_type,
    COUNT(l.loan_id)                            AS total_loans,
    COUNT(CASE WHEN l.loan_status = 'NPA' THEN 1 END) AS npa_count,
    ROUND(
        COUNT(CASE WHEN l.loan_status = 'NPA' THEN 1 END)::NUMERIC
        / COUNT(l.loan_id) * 100
    , 2)                                        AS npa_ratio_pct,
    SUM(CASE WHEN l.loan_status = 'NPA' THEN l.outstanding_balance ELSE 0 END) AS npa_exposure,
    SUM(l.outstanding_balance)                  AS total_outstanding,
    ROUND(AVG(c.credit_score), 0)               AS avg_credit_score
FROM loans l
JOIN customers c ON l.customer_id = c.customer_id
JOIN branches b  ON l.branch_id   = b.branch_id
GROUP BY b.region, l.loan_type
ORDER BY npa_ratio_pct DESC;


-- ─────────────────────────────────────────────────────────────
-- Q4: Customer churn risk — no transactions in last 90 days
-- Shows: NOT EXISTS, date arithmetic, subquery pattern
-- ─────────────────────────────────────────────────────────────
SELECT
    c.customer_id,
    c.first_name || ' ' || c.last_name         AS customer_name,
    c.email,
    c.credit_score,
    a.account_type,
    a.balance,
    MAX(t.transaction_date)                     AS last_txn_date,
    CURRENT_DATE - MAX(t.transaction_date)::DATE AS days_inactive
FROM customers c
JOIN accounts a     ON c.customer_id = a.customer_id
LEFT JOIN transactions t ON a.account_id = t.account_id
WHERE a.status = 'Active'
  AND c.is_active = TRUE
GROUP BY c.customer_id, customer_name, c.email, c.credit_score, a.account_type, a.balance
HAVING MAX(t.transaction_date) < CURRENT_TIMESTAMP - INTERVAL '90 days'
    OR MAX(t.transaction_date) IS NULL
ORDER BY days_inactive DESC NULLS FIRST;


-- ─────────────────────────────────────────────────────────────
-- Q5: Fraud detection — accounts with sudden transaction spikes
-- Shows: window functions, STDDEV, Z-score anomaly detection
-- ─────────────────────────────────────────────────────────────
WITH account_stats AS (
    SELECT
        account_id,
        AVG(amount)     AS mean_amount,
        STDDEV(amount)  AS std_amount
    FROM transactions
    GROUP BY account_id
    HAVING COUNT(*) >= 5        -- need minimum history
),
z_scored AS (
    SELECT
        t.transaction_id,
        t.account_id,
        t.transaction_date,
        t.amount,
        t.channel,
        s.mean_amount,
        ROUND((t.amount - s.mean_amount) / NULLIF(s.std_amount, 0), 2) AS z_score
    FROM transactions t
    JOIN account_stats s ON t.account_id = s.account_id
)
SELECT *
FROM z_scored
WHERE z_score > 3       -- more than 3 standard deviations from mean
ORDER BY z_score DESC;


-- ─────────────────────────────────────────────────────────────
-- Q6: Branch profitability — interest income vs credit risk
-- Shows: complex JOIN, ratio analysis, HAVING filter
-- ─────────────────────────────────────────────────────────────
SELECT
    b.branch_name,
    b.city,
    b.region,
    COUNT(DISTINCT c.customer_id)               AS total_customers,
    COUNT(DISTINCT a.account_id)                AS total_accounts,
    ROUND(SUM(a.balance) / 1000000, 2)          AS deposits_millions,
    COUNT(DISTINCT l.loan_id)                   AS total_loans,
    ROUND(SUM(l.principal_amount) / 1000000, 2) AS loans_disbursed_millions,
    ROUND(SUM(l.outstanding_balance) / 1000000, 2) AS outstanding_millions,
    -- Estimated annual interest income
    ROUND(SUM(l.outstanding_balance * l.interest_rate) / 1000000, 2) AS est_interest_income_millions,
    -- NPA count
    COUNT(CASE WHEN l.loan_status = 'NPA' THEN 1 END) AS npa_count,
    ROUND(AVG(c.credit_score), 0)               AS avg_credit_score
FROM branches b
LEFT JOIN customers c ON b.branch_id = c.branch_id AND c.is_active = TRUE
LEFT JOIN accounts a  ON b.branch_id = a.branch_id AND a.status = 'Active'
LEFT JOIN loans l     ON b.branch_id = l.branch_id
GROUP BY b.branch_id, b.branch_name, b.city, b.region
ORDER BY deposits_millions DESC;


-- ─────────────────────────────────────────────────────────────
-- Q7: Loan repayment cohort analysis
-- Shows: cohort logic, NTILE, window aggregation
-- ─────────────────────────────────────────────────────────────
WITH cohorts AS (
    SELECT
        l.loan_id,
        l.loan_type,
        DATE_TRUNC('quarter', l.disbursement_date)  AS disbursement_cohort,
        l.principal_amount,
        l.outstanding_balance,
        ROUND((l.principal_amount - l.outstanding_balance) / l.principal_amount * 100, 1)
                                                    AS repaid_pct,
        NTILE(4) OVER (ORDER BY l.outstanding_balance / NULLIF(l.principal_amount, 0))
                                                    AS repayment_quartile
    FROM loans l
    WHERE l.loan_status IN ('Active','Closed')
)
SELECT
    TO_CHAR(disbursement_cohort, 'YYYY "Q"Q')       AS cohort,
    loan_type,
    COUNT(*)                                         AS loans_in_cohort,
    ROUND(AVG(repaid_pct), 1)                        AS avg_repaid_pct,
    ROUND(AVG(principal_amount), 0)                  AS avg_loan_size,
    COUNT(CASE WHEN repayment_quartile = 4 THEN 1 END) AS top_repayers
FROM cohorts
GROUP BY disbursement_cohort, loan_type
ORDER BY disbursement_cohort, loan_type;
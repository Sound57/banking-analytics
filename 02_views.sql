-- ============================================================
-- BANKING ANALYTICS SYSTEM
-- File: 02_views.sql
-- Description: Analytical views — window functions, CTEs, aggregations
-- ============================================================

-- ============================================================
-- VIEW 1: customer_360
-- Full customer profile with account summary and risk tier
-- ============================================================
CREATE OR REPLACE VIEW customer_360 AS
WITH account_summary AS (
    SELECT
        a.customer_id,
        COUNT(a.account_id)                             AS total_accounts,
        SUM(a.balance)                                  AS total_balance,
        MAX(a.balance)                                  AS max_balance,
        SUM(CASE WHEN a.account_type = 'Savings'        THEN 1 ELSE 0 END) AS savings_accounts,
        SUM(CASE WHEN a.account_type = 'Fixed Deposit'  THEN 1 ELSE 0 END) AS fd_accounts
    FROM accounts a
    WHERE a.status = 'Active'
    GROUP BY a.customer_id
),
loan_summary AS (
    SELECT
        l.customer_id,
        COUNT(l.loan_id)                                AS total_loans,
        SUM(l.outstanding_balance)                      AS total_loan_outstanding,
        SUM(CASE WHEN l.loan_status = 'NPA'             THEN 1 ELSE 0 END) AS npa_loans
    FROM loans l
    GROUP BY l.customer_id
),
txn_summary AS (
    SELECT
        a.customer_id,
        COUNT(t.transaction_id)                         AS total_transactions,
        SUM(t.amount)                                   AS total_txn_volume,
        MAX(t.transaction_date)                         AS last_transaction_date
    FROM transactions t
    JOIN accounts a ON t.account_id = a.account_id
    GROUP BY a.customer_id
)
SELECT
    c.customer_id,
    c.first_name || ' ' || c.last_name                  AS full_name,
    c.email,
    c.annual_income,
    c.credit_score,
    c.join_date,
    b.branch_name,
    b.city,
    b.region,
    COALESCE(acs.total_accounts, 0)                     AS total_accounts,
    COALESCE(acs.total_balance, 0)                      AS total_balance,
    COALESCE(ls.total_loans, 0)                         AS total_loans,
    COALESCE(ls.total_loan_outstanding, 0)              AS total_loan_outstanding,
    COALESCE(ls.npa_loans, 0)                           AS npa_loans,
    COALESCE(ts.total_transactions, 0)                  AS total_transactions,
    COALESCE(ts.total_txn_volume, 0)                    AS total_txn_volume,
    ts.last_transaction_date,
    -- Risk tier derived from credit score
    CASE
        WHEN c.credit_score >= 750                      THEN 'Prime'
        WHEN c.credit_score >= 650                      THEN 'Near-Prime'
        WHEN c.credit_score >= 550                      THEN 'Sub-Prime'
        ELSE                                                 'High-Risk'
    END                                                 AS risk_tier,
    -- Customer value segment based on balance
    CASE
        WHEN COALESCE(acs.total_balance,0) >= 1000000   THEN 'Platinum'
        WHEN COALESCE(acs.total_balance,0) >= 500000    THEN 'Gold'
        WHEN COALESCE(acs.total_balance,0) >= 100000    THEN 'Silver'
        ELSE                                                 'Standard'
    END                                                 AS value_segment
FROM customers c
LEFT JOIN branches b         ON c.branch_id = b.branch_id
LEFT JOIN account_summary acs ON c.customer_id = acs.customer_id
LEFT JOIN loan_summary ls    ON c.customer_id = ls.customer_id
LEFT JOIN txn_summary ts     ON c.customer_id = ts.customer_id
WHERE c.is_active = TRUE;


-- ============================================================
-- VIEW 2: monthly_branch_performance
-- Branch-level KPIs with month-over-month growth (LAG window fn)
-- ============================================================
CREATE OR REPLACE VIEW monthly_branch_performance AS
WITH monthly AS (
    SELECT
        b.branch_id,
        b.branch_name,
        b.region,
        DATE_TRUNC('month', t.transaction_date)         AS txn_month,
        COUNT(t.transaction_id)                         AS txn_count,
        SUM(t.amount)                                   AS txn_volume,
        SUM(CASE WHEN t.transaction_type = 'Credit'     THEN t.amount ELSE 0 END) AS deposits,
        SUM(CASE WHEN t.transaction_type = 'Debit'      THEN t.amount ELSE 0 END) AS withdrawals,
        COUNT(DISTINCT t.account_id)                    AS active_accounts
    FROM transactions t
    JOIN accounts a  ON t.account_id  = a.account_id
    JOIN branches b  ON a.branch_id   = b.branch_id
    GROUP BY b.branch_id, b.branch_name, b.region, DATE_TRUNC('month', t.transaction_date)
)
SELECT
    *,
    -- Month-over-month volume growth %
    ROUND(
        (txn_volume - LAG(txn_volume) OVER (PARTITION BY branch_id ORDER BY txn_month))
        / NULLIF(LAG(txn_volume) OVER (PARTITION BY branch_id ORDER BY txn_month), 0) * 100
    , 2)                                                AS mom_volume_growth_pct,
    -- Running cumulative volume per branch
    SUM(txn_volume) OVER (
        PARTITION BY branch_id
        ORDER BY txn_month
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    )                                                   AS cumulative_volume,
    -- Branch rank within region for the month
    RANK() OVER (
        PARTITION BY region, txn_month
        ORDER BY txn_volume DESC
    )                                                   AS region_rank
FROM monthly;


-- ============================================================
-- VIEW 3: transaction_risk_flags
-- Every transaction with anomaly scoring using window functions
-- ============================================================
CREATE OR REPLACE VIEW transaction_risk_flags AS
WITH account_stats AS (
    SELECT
        account_id,
        AVG(amount)                                     AS avg_txn_amount,
        STDDEV(amount)                                  AS stddev_amount,
        PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY amount) AS p95_amount
    FROM transactions
    GROUP BY account_id
),
txn_with_stats AS (
    SELECT
        t.*,
        s.avg_txn_amount,
        s.stddev_amount,
        s.p95_amount,
        -- Rolling 24-hour transaction count per account
        COUNT(*) OVER (
            PARTITION BY t.account_id
            ORDER BY t.transaction_date
            RANGE BETWEEN INTERVAL '24 hours' PRECEDING AND CURRENT ROW
        )                                               AS txns_last_24h,
        -- Running balance deviation from account average
        ABS(t.balance_after - AVG(t.balance_after) OVER (PARTITION BY t.account_id))
                                                        AS balance_deviation,
        -- Previous transaction amount for velocity check
        LAG(t.amount) OVER (PARTITION BY t.account_id ORDER BY t.transaction_date)
                                                        AS prev_txn_amount
    FROM transactions t
    JOIN account_stats s ON t.account_id = s.account_id
)
SELECT
    t.transaction_id,
    t.account_id,
    t.transaction_date,
    t.transaction_type,
    t.amount,
    t.channel,
    t.avg_txn_amount,
    t.txns_last_24h,
    -- Composite risk score (0-100)
    LEAST(100, ROUND(
        (CASE WHEN t.amount > t.p95_amount          THEN 30 ELSE 0 END)
      + (CASE WHEN t.txns_last_24h > 10             THEN 25 ELSE 0 END)
      + (CASE WHEN t.amount > t.prev_txn_amount * 5 THEN 25 ELSE 0 END)
      + (CASE WHEN t.is_flagged                     THEN 20 ELSE 0 END)
    , 2))                                           AS risk_score,
    -- Flag reasons concatenated
    CONCAT_WS(' | ',
        CASE WHEN t.amount > t.p95_amount           THEN 'High-value' END,
        CASE WHEN t.txns_last_24h > 10              THEN 'High-frequency' END,
        CASE WHEN t.amount > t.prev_txn_amount * 5  THEN 'Amount-spike' END,
        CASE WHEN t.is_flagged                      THEN 'System-flagged' END
    )                                               AS risk_reasons
FROM txn_with_stats t;


-- ============================================================
-- VIEW 4: loan_portfolio_health
-- Loan book analysis — aging buckets, NPA ratio, collection rates
-- ============================================================
CREATE OR REPLACE VIEW loan_portfolio_health AS
WITH payment_history AS (
    SELECT
        loan_id,
        COUNT(payment_id)                               AS payments_made,
        SUM(amount_paid)                                AS total_paid,
        MAX(days_overdue)                               AS max_days_overdue,
        AVG(days_overdue)                               AS avg_days_overdue,
        SUM(penalty)                                    AS total_penalty
    FROM loan_payments
    GROUP BY loan_id
)
SELECT
    l.loan_id,
    c.first_name || ' ' || c.last_name                 AS customer_name,
    c.credit_score,
    l.loan_type,
    l.principal_amount,
    l.outstanding_balance,
    l.interest_rate,
    l.loan_status,
    l.disbursement_date,
    l.maturity_date,
    b.branch_name,
    b.region,
    COALESCE(ph.payments_made, 0)                       AS payments_made,
    COALESCE(ph.total_paid, 0)                          AS total_paid,
    COALESCE(ph.max_days_overdue, 0)                    AS max_days_overdue,
    COALESCE(ph.total_penalty, 0)                       AS total_penalty,
    -- DPD (Days Past Due) bucket
    CASE
        WHEN COALESCE(ph.max_days_overdue, 0) = 0       THEN 'Standard'
        WHEN ph.max_days_overdue <= 30                  THEN 'SMA-0 (1-30 DPD)'
        WHEN ph.max_days_overdue <= 60                  THEN 'SMA-1 (31-60 DPD)'
        WHEN ph.max_days_overdue <= 90                  THEN 'SMA-2 (61-90 DPD)'
        ELSE                                                 'NPA (>90 DPD)'
    END                                                 AS dpd_bucket,
    -- Loan-to-income ratio
    ROUND(l.principal_amount / NULLIF(c.annual_income, 0), 2)
                                                        AS loan_to_income_ratio,
    -- Collection efficiency %
    ROUND(COALESCE(ph.total_paid, 0) /
          NULLIF(l.principal_amount - l.outstanding_balance + COALESCE(ph.total_paid,0), 0) * 100
    , 2)                                                AS collection_efficiency_pct
FROM loans l
JOIN customers c ON l.customer_id = c.customer_id
JOIN branches b  ON l.branch_id   = b.branch_id
LEFT JOIN payment_history ph ON l.loan_id = ph.loan_id;


-- ============================================================
-- VIEW 5: daily_transaction_summary
-- Aggregated daily dashboard feed
-- ============================================================
CREATE OR REPLACE VIEW daily_transaction_summary AS
SELECT
    DATE(transaction_date)                              AS txn_date,
    transaction_type,
    channel,
    COUNT(*)                                            AS txn_count,
    SUM(amount)                                         AS total_amount,
    AVG(amount)                                         AS avg_amount,
    MAX(amount)                                         AS max_amount,
    COUNT(CASE WHEN is_flagged THEN 1 END)              AS flagged_count,
    -- 7-day rolling average transaction volume
    AVG(SUM(amount)) OVER (
        ORDER BY DATE(transaction_date)
        ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
    )                                                   AS rolling_7d_avg
FROM transactions
GROUP BY DATE(transaction_date), transaction_type, channel;
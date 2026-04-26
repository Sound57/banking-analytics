-- ============================================================
-- BANKING ANALYTICS SYSTEM
-- File: 01_schema.sql
-- Description: Core schema — tables, constraints, indexes
-- Compatible: Oracle 19c+ / PostgreSQL 14+ (ANSI SQL)
-- ============================================================

-- Drop in reverse dependency order (safe re-run)
DROP TABLE IF EXISTS fraud_alerts       CASCADE;
DROP TABLE IF EXISTS loan_payments      CASCADE;
DROP TABLE IF EXISTS loans              CASCADE;
DROP TABLE IF EXISTS transactions       CASCADE;
DROP TABLE IF EXISTS accounts           CASCADE;
DROP TABLE IF EXISTS customers          CASCADE;
DROP TABLE IF EXISTS branches           CASCADE;
DROP TABLE IF EXISTS audit_log          CASCADE;

-- ============================================================
-- 1. BRANCHES
-- ============================================================
CREATE TABLE branches (
    branch_id       SERIAL          PRIMARY KEY,
    branch_name     VARCHAR(100)    NOT NULL,
    city            VARCHAR(80)     NOT NULL,
    state           VARCHAR(50)     NOT NULL,
    region          VARCHAR(30)     NOT NULL CHECK (region IN ('North','South','East','West','Central')),
    established_dt  DATE            NOT NULL,
    is_active       BOOLEAN         DEFAULT TRUE
);

-- ============================================================
-- 2. CUSTOMERS
-- ============================================================
CREATE TABLE customers (
    customer_id     SERIAL          PRIMARY KEY,
    first_name      VARCHAR(60)     NOT NULL,
    last_name       VARCHAR(60)     NOT NULL,
    email           VARCHAR(120)    UNIQUE NOT NULL,
    phone           VARCHAR(20),
    date_of_birth   DATE            NOT NULL,
    gender          CHAR(1)         CHECK (gender IN ('M','F','O')),
    occupation      VARCHAR(80),
    annual_income   NUMERIC(14,2)   CHECK (annual_income >= 0),
    credit_score    SMALLINT        CHECK (credit_score BETWEEN 300 AND 900),
    join_date       DATE            NOT NULL DEFAULT CURRENT_DATE,
    branch_id       INT             REFERENCES branches(branch_id),
    is_active       BOOLEAN         DEFAULT TRUE
);

CREATE INDEX idx_customers_branch  ON customers(branch_id);
CREATE INDEX idx_customers_credit  ON customers(credit_score);

-- ============================================================
-- 3. ACCOUNTS
-- ============================================================
CREATE TABLE accounts (
    account_id      SERIAL          PRIMARY KEY,
    customer_id     INT             NOT NULL REFERENCES customers(customer_id),
    account_number  VARCHAR(20)     UNIQUE NOT NULL,
    account_type    VARCHAR(20)     NOT NULL CHECK (account_type IN ('Savings','Checking','Fixed Deposit','Loan')),
    balance         NUMERIC(16,2)   NOT NULL DEFAULT 0.00,
    interest_rate   NUMERIC(5,4)    NOT NULL DEFAULT 0.0350,   -- e.g. 0.0350 = 3.50%
    open_date       DATE            NOT NULL DEFAULT CURRENT_DATE,
    close_date      DATE,
    status          VARCHAR(15)     NOT NULL DEFAULT 'Active'
                                    CHECK (status IN ('Active','Dormant','Closed','Frozen')),
    branch_id       INT             REFERENCES branches(branch_id),
    CONSTRAINT chk_balance CHECK (balance >= -50000)           -- allow overdraft up to 50k
);

CREATE INDEX idx_accounts_customer ON accounts(customer_id);
CREATE INDEX idx_accounts_status   ON accounts(status);

-- ============================================================
-- 4. TRANSACTIONS
-- ============================================================
CREATE TABLE transactions (
    transaction_id      SERIAL          PRIMARY KEY,
    account_id          INT             NOT NULL REFERENCES accounts(account_id),
    transaction_date    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    transaction_type    VARCHAR(20)     NOT NULL
                                        CHECK (transaction_type IN ('Credit','Debit','Transfer','ATM','Online','Fee')),
    amount              NUMERIC(14,2)   NOT NULL CHECK (amount > 0),
    balance_after       NUMERIC(16,2)   NOT NULL,
    description         VARCHAR(200),
    channel             VARCHAR(20)     CHECK (channel IN ('Branch','ATM','Online','Mobile','NEFT','RTGS')),
    reference_no        VARCHAR(30)     UNIQUE,
    is_flagged          BOOLEAN         DEFAULT FALSE
);

CREATE INDEX idx_txn_account  ON transactions(account_id);
CREATE INDEX idx_txn_date     ON transactions(transaction_date);
CREATE INDEX idx_txn_type     ON transactions(transaction_type);
CREATE INDEX idx_txn_flagged  ON transactions(is_flagged) WHERE is_flagged = TRUE;

-- ============================================================
-- 5. LOANS
-- ============================================================
CREATE TABLE loans (
    loan_id             SERIAL          PRIMARY KEY,
    customer_id         INT             NOT NULL REFERENCES customers(customer_id),
    loan_type           VARCHAR(30)     NOT NULL
                                        CHECK (loan_type IN ('Home','Personal','Auto','Education','Business')),
    principal_amount    NUMERIC(14,2)   NOT NULL CHECK (principal_amount > 0),
    interest_rate       NUMERIC(5,4)    NOT NULL,
    tenure_months       SMALLINT        NOT NULL CHECK (tenure_months BETWEEN 6 AND 360),
    emi_amount          NUMERIC(12,2)   NOT NULL,
    disbursement_date   DATE            NOT NULL,
    maturity_date       DATE            NOT NULL,
    outstanding_balance NUMERIC(14,2)   NOT NULL,
    loan_status         VARCHAR(15)     NOT NULL DEFAULT 'Active'
                                        CHECK (loan_status IN ('Active','Closed','Defaulted','NPA')),
    branch_id           INT             REFERENCES branches(branch_id),
    CONSTRAINT chk_maturity CHECK (maturity_date > disbursement_date)
);

CREATE INDEX idx_loans_customer ON loans(customer_id);
CREATE INDEX idx_loans_status   ON loans(loan_status);

-- ============================================================
-- 6. LOAN PAYMENTS
-- ============================================================
CREATE TABLE loan_payments (
    payment_id      SERIAL          PRIMARY KEY,
    loan_id         INT             NOT NULL REFERENCES loans(loan_id),
    payment_date    DATE            NOT NULL DEFAULT CURRENT_DATE,
    amount_paid     NUMERIC(12,2)   NOT NULL CHECK (amount_paid > 0),
    principal_paid  NUMERIC(12,2)   NOT NULL,
    interest_paid   NUMERIC(12,2)   NOT NULL,
    penalty         NUMERIC(10,2)   DEFAULT 0.00,
    payment_mode    VARCHAR(20)     CHECK (payment_mode IN ('Auto-debit','Online','Branch','NEFT')),
    days_overdue    SMALLINT        DEFAULT 0
);

CREATE INDEX idx_lp_loan ON loan_payments(loan_id);

-- ============================================================
-- 7. FRAUD ALERTS
-- ============================================================
CREATE TABLE fraud_alerts (
    alert_id            SERIAL          PRIMARY KEY,
    transaction_id      INT             NOT NULL REFERENCES transactions(transaction_id),
    account_id          INT             NOT NULL REFERENCES accounts(account_id),
    alert_date          TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    alert_reason        VARCHAR(200)    NOT NULL,
    risk_score          NUMERIC(5,2)    CHECK (risk_score BETWEEN 0 AND 100),
    status              VARCHAR(15)     DEFAULT 'Open'
                                        CHECK (status IN ('Open','Investigating','Resolved','False Positive')),
    resolved_date       TIMESTAMP
);

-- ============================================================
-- 8. AUDIT LOG (populated by triggers)
-- ============================================================
CREATE TABLE audit_log (
    log_id          SERIAL          PRIMARY KEY,
    table_name      VARCHAR(50)     NOT NULL,
    operation       VARCHAR(10)     NOT NULL CHECK (operation IN ('INSERT','UPDATE','DELETE')),
    record_id       INT             NOT NULL,
    changed_at      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    changed_by      VARCHAR(60)     DEFAULT CURRENT_USER,
    old_values      TEXT,
    new_values      TEXT
);
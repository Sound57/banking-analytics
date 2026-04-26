-- ============================================================
-- BANKING ANALYTICS SYSTEM
-- File: 03_procedures_triggers.sql
-- Description: Stored procedures, functions, triggers
-- Compatible: PostgreSQL 14+ (PL/pgSQL)
-- ============================================================


-- ============================================================
-- FUNCTION 1: calculate_emi
-- Standard EMI calculation: E = P*r*(1+r)^n / ((1+r)^n - 1)
-- ============================================================
CREATE OR REPLACE FUNCTION calculate_emi(
    p_principal     NUMERIC,
    p_annual_rate   NUMERIC,     -- e.g. 0.085 for 8.5%
    p_months        INT
)
RETURNS NUMERIC AS $$
DECLARE
    v_monthly_rate  NUMERIC;
    v_emi           NUMERIC;
BEGIN
    IF p_months <= 0 OR p_principal <= 0 THEN
        RAISE EXCEPTION 'Principal and tenure must be positive values.';
    END IF;

    v_monthly_rate := p_annual_rate / 12.0;

    IF v_monthly_rate = 0 THEN
        v_emi := p_principal / p_months;
    ELSE
        v_emi := p_principal
                 * v_monthly_rate
                 * POWER(1 + v_monthly_rate, p_months)
                 / (POWER(1 + v_monthly_rate, p_months) - 1);
    END IF;

    RETURN ROUND(v_emi, 2);
END;
$$ LANGUAGE plpgsql IMMUTABLE;


-- ============================================================
-- FUNCTION 2: get_risk_tier
-- Classify customer by credit score
-- ============================================================
CREATE OR REPLACE FUNCTION get_risk_tier(p_credit_score INT)
RETURNS VARCHAR AS $$
BEGIN
    RETURN CASE
        WHEN p_credit_score >= 750 THEN 'Prime'
        WHEN p_credit_score >= 650 THEN 'Near-Prime'
        WHEN p_credit_score >= 550 THEN 'Sub-Prime'
        ELSE 'High-Risk'
    END;
END;
$$ LANGUAGE plpgsql IMMUTABLE;


-- ============================================================
-- PROCEDURE 1: process_transaction
-- Safely processes a debit/credit with balance validation,
-- updates account balance, and flags large transactions.
-- ============================================================
CREATE OR REPLACE PROCEDURE process_transaction(
    p_account_id        INT,
    p_type              VARCHAR,
    p_amount            NUMERIC,
    p_description       VARCHAR,
    p_channel           VARCHAR
)
LANGUAGE plpgsql AS $$
DECLARE
    v_current_balance   NUMERIC;
    v_new_balance       NUMERIC;
    v_ref_no            VARCHAR;
    v_account_status    VARCHAR;
BEGIN
    -- Validate account exists and is active
    SELECT balance, status
      INTO v_current_balance, v_account_status
      FROM accounts
     WHERE account_id = p_account_id
       FOR UPDATE;                           -- row-level lock prevents race conditions

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Account % not found.', p_account_id;
    END IF;

    IF v_account_status NOT IN ('Active') THEN
        RAISE EXCEPTION 'Account % is %. Transactions not permitted.', p_account_id, v_account_status;
    END IF;

    -- Calculate new balance
    IF p_type IN ('Credit', 'Transfer') THEN
        v_new_balance := v_current_balance + p_amount;
    ELSIF p_type IN ('Debit', 'ATM', 'Online', 'Fee') THEN
        v_new_balance := v_current_balance - p_amount;
        IF v_new_balance < -50000 THEN
            RAISE EXCEPTION 'Insufficient funds. Available balance: %', v_current_balance;
        END IF;
    ELSE
        RAISE EXCEPTION 'Unknown transaction type: %', p_type;
    END IF;

    -- Generate reference number
    v_ref_no := 'TXN' || TO_CHAR(NOW(), 'YYYYMMDDHH24MI') || LPAD(p_account_id::TEXT, 5, '0');

    -- Insert transaction
    INSERT INTO transactions (
        account_id, transaction_type, amount, balance_after,
        description, channel, reference_no,
        is_flagged
    ) VALUES (
        p_account_id, p_type, p_amount, v_new_balance,
        p_description, p_channel, v_ref_no,
        -- Auto-flag transactions above 500,000
        CASE WHEN p_amount > 500000 THEN TRUE ELSE FALSE END
    );

    -- Update account balance
    UPDATE accounts
       SET balance = v_new_balance
     WHERE account_id = p_account_id;

    RAISE NOTICE 'Transaction processed. Account: %, New Balance: %', p_account_id, v_new_balance;

EXCEPTION
    WHEN OTHERS THEN
        RAISE;   -- re-raise so calling code receives the error
END;
$$;


-- ============================================================
-- PROCEDURE 2: disburse_loan
-- Creates a loan record, calculates EMI, and opens a linked account
-- ============================================================
CREATE OR REPLACE PROCEDURE disburse_loan(
    p_customer_id       INT,
    p_loan_type         VARCHAR,
    p_principal         NUMERIC,
    p_annual_rate       NUMERIC,
    p_tenure_months     INT,
    p_branch_id         INT
)
LANGUAGE plpgsql AS $$
DECLARE
    v_emi               NUMERIC;
    v_loan_id           INT;
    v_maturity          DATE;
BEGIN
    -- Validate customer exists and is active
    IF NOT EXISTS (SELECT 1 FROM customers WHERE customer_id = p_customer_id AND is_active = TRUE) THEN
        RAISE EXCEPTION 'Customer % not found or inactive.', p_customer_id;
    END IF;

    -- Calculate EMI using function
    v_emi       := calculate_emi(p_principal, p_annual_rate, p_tenure_months);
    v_maturity  := CURRENT_DATE + (p_tenure_months || ' months')::INTERVAL;

    -- Insert loan record
    INSERT INTO loans (
        customer_id, loan_type, principal_amount, interest_rate,
        tenure_months, emi_amount, disbursement_date, maturity_date,
        outstanding_balance, loan_status, branch_id
    ) VALUES (
        p_customer_id, p_loan_type, p_principal, p_annual_rate,
        p_tenure_months, v_emi, CURRENT_DATE, v_maturity,
        p_principal, 'Active', p_branch_id
    ) RETURNING loan_id INTO v_loan_id;

    RAISE NOTICE 'Loan % disbursed. EMI: % | Maturity: %', v_loan_id, v_emi, v_maturity;
END;
$$;


-- ============================================================
-- PROCEDURE 3: record_loan_payment
-- Records an EMI payment, updates outstanding balance,
-- marks loan as Closed when fully paid, and penalises late payments.
-- ============================================================
CREATE OR REPLACE PROCEDURE record_loan_payment(
    p_loan_id       INT,
    p_amount_paid   NUMERIC,
    p_payment_mode  VARCHAR,
    p_days_overdue  INT DEFAULT 0
)
LANGUAGE plpgsql AS $$
DECLARE
    v_loan              RECORD;
    v_interest_paid     NUMERIC;
    v_principal_paid    NUMERIC;
    v_penalty           NUMERIC := 0;
    v_new_outstanding   NUMERIC;
BEGIN
    SELECT * INTO v_loan FROM loans WHERE loan_id = p_loan_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Loan % not found.', p_loan_id;
    END IF;
    IF v_loan.loan_status NOT IN ('Active') THEN
        RAISE EXCEPTION 'Loan % status is %. Cannot accept payment.', p_loan_id, v_loan.loan_status;
    END IF;

    -- Late penalty: 2% per annum on overdue amount per day
    IF p_days_overdue > 0 THEN
        v_penalty := ROUND(v_loan.emi_amount * 0.02 / 365 * p_days_overdue, 2);
    END IF;

    -- Split payment into interest and principal
    v_interest_paid  := ROUND(v_loan.outstanding_balance * v_loan.interest_rate / 12, 2);
    v_principal_paid := GREATEST(0, p_amount_paid - v_interest_paid - v_penalty);
    v_new_outstanding := GREATEST(0, v_loan.outstanding_balance - v_principal_paid);

    INSERT INTO loan_payments (
        loan_id, payment_date, amount_paid, principal_paid,
        interest_paid, penalty, payment_mode, days_overdue
    ) VALUES (
        p_loan_id, CURRENT_DATE, p_amount_paid, v_principal_paid,
        v_interest_paid, v_penalty, p_payment_mode, p_days_overdue
    );

    -- Update outstanding balance
    UPDATE loans
       SET outstanding_balance = v_new_outstanding,
           loan_status = CASE WHEN v_new_outstanding = 0 THEN 'Closed' ELSE loan_status END
     WHERE loan_id = p_loan_id;

    RAISE NOTICE 'Payment recorded. Loan %, Outstanding: %, Penalty: %',
                  p_loan_id, v_new_outstanding, v_penalty;
END;
$$;


-- ============================================================
-- TRIGGER 1: trg_audit_accounts
-- Logs every INSERT / UPDATE / DELETE on accounts table
-- ============================================================
CREATE OR REPLACE FUNCTION fn_audit_accounts()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO audit_log(table_name, operation, record_id, new_values)
        VALUES ('accounts', 'INSERT', NEW.account_id,
                'status=' || NEW.status || ', balance=' || NEW.balance);

    ELSIF TG_OP = 'UPDATE' THEN
        -- Only log if balance or status actually changed
        IF OLD.balance <> NEW.balance OR OLD.status <> NEW.status THEN
            INSERT INTO audit_log(table_name, operation, record_id, old_values, new_values)
            VALUES ('accounts', 'UPDATE', NEW.account_id,
                    'balance=' || OLD.balance || ', status=' || OLD.status,
                    'balance=' || NEW.balance || ', status=' || NEW.status);
        END IF;

    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO audit_log(table_name, operation, record_id, old_values)
        VALUES ('accounts', 'DELETE', OLD.account_id,
                'status=' || OLD.status || ', balance=' || OLD.balance);
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_audit_accounts
AFTER INSERT OR UPDATE OR DELETE ON accounts
FOR EACH ROW EXECUTE FUNCTION fn_audit_accounts();


-- ============================================================
-- TRIGGER 2: trg_fraud_detect
-- Automatically raises a fraud alert when a transaction
-- is flagged or amount exceeds 1,000,000
-- ============================================================
CREATE OR REPLACE FUNCTION fn_fraud_detect()
RETURNS TRIGGER AS $$
DECLARE
    v_risk_score    NUMERIC := 0;
    v_reason        TEXT    := '';
BEGIN
    -- Score: large transaction
    IF NEW.amount > 1000000 THEN
        v_risk_score := v_risk_score + 40;
        v_reason     := v_reason || 'Amount exceeds 10L; ';
    ELSIF NEW.amount > 500000 THEN
        v_risk_score := v_risk_score + 20;
        v_reason     := v_reason || 'Amount exceeds 5L; ';
    END IF;

    -- Score: system-flagged
    IF NEW.is_flagged THEN
        v_risk_score := v_risk_score + 30;
        v_reason     := v_reason || 'System flagged; ';
    END IF;

    -- Only insert alert if risk crosses threshold
    IF v_risk_score >= 20 THEN
        INSERT INTO fraud_alerts (
            transaction_id, account_id, alert_reason, risk_score, status
        ) VALUES (
            NEW.transaction_id, NEW.account_id,
            TRIM(TRAILING '; ' FROM v_reason),
            LEAST(v_risk_score, 100),
            'Open'
        );
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_fraud_detect
AFTER INSERT ON transactions
FOR EACH ROW EXECUTE FUNCTION fn_fraud_detect();


-- ============================================================
-- TRIGGER 3: trg_update_loan_status
-- Auto-marks loans as NPA when days_overdue exceeds 90
-- ============================================================
CREATE OR REPLACE FUNCTION fn_update_loan_status()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.days_overdue > 90 THEN
        UPDATE loans
           SET loan_status = 'NPA'
         WHERE loan_id = NEW.loan_id
           AND loan_status = 'Active';

        RAISE NOTICE 'Loan % marked as NPA due to % days overdue.', NEW.loan_id, NEW.days_overdue;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_update_loan_status
AFTER INSERT ON loan_payments
FOR EACH ROW EXECUTE FUNCTION fn_update_loan_status();
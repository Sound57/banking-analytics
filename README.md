# 🏦 Vault Analytics — Banking Intelligence System

A production-style **Banking Analytics System** built with PostgreSQL (PL/pgSQL), Python, and Plotly Dash. This project demonstrates end-to-end data engineering and analytics skills — from database schema design and stored procedures to an interactive real-time dashboard.

---

## 📌 Project Overview

This system simulates a real-world banking environment with **500 customers, 750 accounts, 8,000 transactions, and 200 loans** across 20 branches in India. It showcases advanced SQL engineering combined with Python-based data visualisation.

**Key highlights for recruiters:**
- Advanced PL/pgSQL — stored procedures, triggers, window functions, CTEs
- Realistic synthetic data generation with correlated financial attributes
- Interactive Plotly Dash dashboard with live filters and 8 chart panels
- Production-style code structure with proper error handling and constraints

---

## 🛠️ Tech Stack

| Layer | Technology |
|---|---|
| Database | PostgreSQL 14+ |
| Query Language | PL/pgSQL (stored procedures, triggers, views) |
| Data Generation | Python, Faker, NumPy |
| Dashboard | Plotly Dash, Dash Bootstrap Components |
| DB Connector | SQLAlchemy, psycopg2 |
| Data Processing | Pandas |

---

## 📁 Project Structure

```
banking/
│
├── sql/
│   ├── 01_schema.sql              # Tables, constraints, indexes
│   ├── 02_views.sql               # 5 analytical views with window functions
│   ├── 03_procedures_triggers.sql # Stored procedures, functions, triggers
│   └── 04_analytical_queries.sql  # 7 advanced analytical queries
│
├── generate_data.py               # Synthetic data generator
├── dashboard.py                   # Plotly Dash interactive dashboard
├── requirements.txt
└── README.md
```

---

## 🗄️ Database Design

### Tables (8)
| Table | Description |
|---|---|
| `branches` | 20 bank branches across India with region mapping |
| `customers` | 500 customers with income, credit score, occupation |
| `accounts` | 750 accounts (Savings, Checking, Fixed Deposit) |
| `transactions` | 8,000 transactions with channel and fraud flags |
| `loans` | 200 loans across 5 loan types with EMI details |
| `loan_payments` | EMI payment history with overdue tracking |
| `fraud_alerts` | Auto-generated fraud alerts via triggers |
| `audit_log` | Full audit trail populated by triggers |

### Analytical Views (5)
| View | What it shows |
|---|---|
| `customer_360` | Full customer profile — balance, loans, risk tier, value segment |
| `monthly_branch_performance` | Month-over-month growth using `LAG()` window function |
| `transaction_risk_flags` | Z-score anomaly detection with composite risk scoring |
| `loan_portfolio_health` | DPD buckets, NPA classification, collection efficiency |
| `daily_transaction_summary` | 7-day rolling average using `ROWS BETWEEN` window frame |

---

## ⚙️ PL/pgSQL Components

### Stored Procedures
- **`process_transaction()`** — Validates account status, calculates new balance, applies row-level locks, auto-flags large transactions
- **`disburse_loan()`** — Calculates EMI using the standard formula, creates loan record with maturity date
- **`record_loan_payment()`** — Splits EMI into principal/interest, applies late penalties, auto-closes paid loans

### Functions
- **`calculate_emi()`** — Standard EMI formula: `E = P·r·(1+r)ⁿ / ((1+r)ⁿ - 1)`
- **`get_risk_tier()`** — Classifies customers by credit score band

### Triggers
- **`trg_audit_accounts`** — Logs every INSERT/UPDATE/DELETE on accounts to audit_log
- **`trg_fraud_detect`** — Auto-raises fraud alerts for high-value or suspicious transactions
- **`trg_update_loan_status`** — Auto-marks loans as NPA when overdue exceeds 90 days

---

## 📊 Dashboard Features

8 interactive panels with region and loan-type filters:

- **KPI Header** — Total customers, active accounts, deposits (₹M), loan book, NPA ratio, open fraud alerts
- **Monthly Transaction Volume** — Grouped bar + line combo showing credits, debits, and total volume trend
- **Channel Mix** — Donut chart of transaction volume by channel (ATM, Online, Mobile, NEFT etc.)
- **Loan Portfolio** — Outstanding balance by loan type and status (Active / NPA / Closed)
- **Risk Tier Distribution** — Customer segmentation by credit score band
- **Credit Score vs Balance** — Scatter plot coloured by risk tier, sized by income
- **Fraud Alert Trend** — Area chart of daily fraud alerts vs resolved cases
- **Branch Performance** — Horizontal bar chart of top branches by deposit volume
- **Top 15 Customers** — Paginated table with balance, credit score, and region

---

## 🚀 Setup & Run

### Prerequisites
- PostgreSQL 14+ with pgAdmin
- Python 3.10+

### 1. Clone the repository
```bash
git clone https://github.com/yourusername/banking-analytics.git
cd banking-analytics
```

### 2. Install Python dependencies
```bash
pip install -r requirements.txt
```

### 3. Create database in pgAdmin
- Open pgAdmin → Right-click Databases → Create → Name it `banking_db`

### 4. Run SQL files in pgAdmin (in order)
Open each file in pgAdmin Query Tool and press **F5**:
```
01_schema.sql          → Creates all tables
02_views.sql           → Creates analytical views
03_procedures_triggers.sql → Creates procedures and triggers
04_analytical_queries.sql  → Portfolio of analytical queries
```

### 5. Update database password
In both `generate_data.py` and `dashboard.py`, find:
```python
"password": "postgres",   # ← change to your pgAdmin password
```

### 6. Generate synthetic data
```bash
python generate_data.py
```
Expected output:
```
✅ branches:      20 rows inserted
✅ customers:     500 rows inserted
✅ accounts:      750 rows inserted
✅ transactions:  8000 rows inserted
✅ loans:         200 rows inserted
✅ loan_payments: ~800 rows inserted
```

### 7. Launch the dashboard
```bash
python dashboard.py
```
Open browser at → **http://localhost:8050**

---

## 📈 Sample SQL — Window Function Query

```sql
-- Month-over-month transaction growth with running total
WITH monthly AS (
    SELECT
        DATE_TRUNC('month', transaction_date) AS month,
        SUM(amount)                           AS volume
    FROM transactions
    GROUP BY DATE_TRUNC('month', transaction_date)
)
SELECT
    TO_CHAR(month, 'Mon YYYY') AS month_label,
    ROUND(volume / 1000000, 2) AS volume_millions,
    ROUND(
        (volume - LAG(volume) OVER (ORDER BY month))
        / NULLIF(LAG(volume) OVER (ORDER BY month), 0) * 100
    , 2)                       AS mom_growth_pct,
    SUM(volume) OVER (ORDER BY month) AS running_total
FROM monthly
ORDER BY month;
```

---

## 🧠 Skills Demonstrated

- **Database Design** — normalised schema, foreign keys, check constraints, indexes
- **Advanced SQL** — window functions (`LAG`, `RANK`, `PERCENT_RANK`, `NTILE`, rolling frames), CTEs, subqueries, conditional aggregation
- **PL/pgSQL** — stored procedures with exception handling, row-level locking, functions, triggers
- **Data Engineering** — realistic synthetic data generation with correlated attributes
- **Data Visualisation** — multi-panel interactive dashboard with live filters
- **Python** — SQLAlchemy, Pandas, Plotly Dash, Faker

---

## 📄 License

MIT License — free to use, modify, and distribute.

---

*Built as a portfolio project to demonstrate SQL and analytics engineering skills.*

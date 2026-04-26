"""
generate_data.py
----------------
Generates realistic synthetic banking data and loads it into PostgreSQL.

Design principles:
- Realistic Indian banking context (names, cities, branches)
- Internally consistent: credit scores affect loan rates, 
  balances affect transaction sizes, fraud follows realistic patterns
- Correlated data: high-income customers → higher balances → larger loans

Run: python generate_data.py
"""

import random
import string
from datetime import date, datetime, timedelta
from typing import List, Tuple

import numpy as np
import pandas as pd
import psycopg2
from faker import Faker

fake = Faker('en_IN')   # Indian locale for realistic names/cities
random.seed(42)
np.random.seed(42)

# ── DB Connection ──────────────────────────────────────────────────────────────
DB_CONFIG = {
    "host":     "localhost",
    "port":     5432,
    "database": "banking_db",
    "user":     "postgres",
    "password": "106308",       # change to your password
}

# ── Constants ──────────────────────────────────────────────────────────────────
N_BRANCHES    = 20
N_CUSTOMERS   = 500
N_ACCOUNTS    = 750    # some customers have multiple accounts
N_LOANS       = 200
N_TRANSACTIONS = 8000

INDIAN_CITIES = [
    ("Mumbai",      "Maharashtra", "West"),
    ("Delhi",       "Delhi",       "North"),
    ("Bengaluru",   "Karnataka",   "South"),
    ("Chennai",     "Tamil Nadu",  "South"),
    ("Hyderabad",   "Telangana",   "South"),
    ("Kolkata",     "West Bengal", "East"),
    ("Pune",        "Maharashtra", "West"),
    ("Ahmedabad",   "Gujarat",     "West"),
    ("Jaipur",      "Rajasthan",   "North"),
    ("Lucknow",     "UP",          "North"),
    ("Bhopal",      "MP",          "Central"),
    ("Indore",      "MP",          "Central"),
    ("Nagpur",      "Maharashtra", "West"),
    ("Surat",       "Gujarat",     "West"),
    ("Patna",       "Bihar",       "East"),
    ("Bhubaneswar", "Odisha",      "East"),
    ("Chandigarh",  "Punjab",      "North"),
    ("Kochi",       "Kerala",      "South"),
    ("Coimbatore",  "Tamil Nadu",  "South"),
    ("Visakhapatnam","AP",         "South"),
]

OCCUPATIONS = [
    "Software Engineer", "Doctor", "Teacher", "Business Owner",
    "Accountant", "Lawyer", "Government Employee", "Retail Manager",
    "Nurse", "Architect", "Sales Executive", "Pharmacist",
    "Professor", "Marketing Manager", "Data Analyst", "Civil Engineer",
]

LOAN_TYPES    = ["Home", "Personal", "Auto", "Education", "Business"]
LOAN_RATES    = {"Home": 0.085, "Personal": 0.135, "Auto": 0.095, "Education": 0.075, "Business": 0.115}
LOAN_TENURES  = {"Home": (120, 240), "Personal": (12, 60), "Auto": (36, 84), "Education": (60, 120), "Business": (24, 84)}

TXN_TYPES     = ["Credit", "Debit", "Transfer", "ATM", "Online", "Fee"]
TXN_CHANNELS  = ["Branch", "ATM", "Online", "Mobile", "NEFT", "RTGS"]
PAYMENT_MODES = ["Auto-debit", "Online", "Branch", "NEFT"]
ACCOUNT_TYPES = ["Savings", "Checking", "Fixed Deposit"]


def random_date(start: date, end: date) -> date:
    return start + timedelta(days=random.randint(0, (end - start).days))


def generate_account_number(customer_id: int, seq: int) -> str:
    return f"ACC{customer_id:05d}{seq:02d}{random.randint(1000, 9999)}"


def generate_ref_no() -> str:
    return "REF" + "".join(random.choices(string.digits, k=12))


# ── 1. BRANCHES ───────────────────────────────────────────────────────────────
def generate_branches() -> pd.DataFrame:
    rows = []
    for i, (city, state, region) in enumerate(INDIAN_CITIES):
        rows.append({
            "branch_name":    f"{city} {['Main', 'North', 'South', 'East', 'West', 'Central'][i % 6]} Branch",
            "city":           city,
            "state":          state,
            "region":         region,
            "established_dt": random_date(date(2000, 1, 1), date(2018, 12, 31)),
            "is_active":      True,
        })
    return pd.DataFrame(rows)


# ── 2. CUSTOMERS ─────────────────────────────────────────────────────────────
def generate_customers(branch_ids: List[int]) -> pd.DataFrame:
    rows = []
    for _ in range(N_CUSTOMERS):
        # Credit score follows a realistic bell-curve distribution
        credit_score = int(np.clip(np.random.normal(680, 80), 300, 900))
        # Income correlated with occupation
        occupation   = random.choice(OCCUPATIONS)
        base_income  = {
            "Software Engineer": 1200000, "Doctor": 2000000, "Teacher": 600000,
            "Business Owner": 2500000, "Accountant": 800000, "Lawyer": 1800000,
            "Government Employee": 700000, "Retail Manager": 650000,
            "Nurse": 500000, "Architect": 1100000, "Sales Executive": 750000,
            "Pharmacist": 900000, "Professor": 900000, "Marketing Manager": 1000000,
            "Data Analyst": 950000, "Civil Engineer": 850000,
        }.get(occupation, 800000)
        annual_income = round(base_income * np.random.uniform(0.7, 1.5), -3)

        dob = random_date(date(1960, 1, 1), date(2000, 12, 31))
        rows.append({
            "first_name":    fake.first_name(),
            "last_name":     fake.last_name(),
            "email":         fake.unique.email(),
            "phone":         fake.phone_number()[:15],
            "date_of_birth": dob,
            "gender":        random.choice(["M", "F", "M", "F", "M"]),  # slight male skew (realistic)
            "occupation":    occupation,
            "annual_income": annual_income,
            "credit_score":  credit_score,
            "join_date":     random_date(date(2015, 1, 1), date(2024, 6, 30)),
            "branch_id":     random.choice(branch_ids),
            "is_active":     True,
        })
    return pd.DataFrame(rows)


# ── 3. ACCOUNTS ──────────────────────────────────────────────────────────────
def generate_accounts(customer_ids: List[int], branch_ids: List[int]) -> pd.DataFrame:
    rows = []
    seq  = {}
    for _ in range(N_ACCOUNTS):
        cid = random.choice(customer_ids)
        seq[cid] = seq.get(cid, 0) + 1
        acc_type  = random.choices(ACCOUNT_TYPES, weights=[0.5, 0.3, 0.2])[0]

        # Balance correlated with account type
        if acc_type == "Fixed Deposit":
            balance = round(random.uniform(100000, 5000000), 2)
        elif acc_type == "Savings":
            balance = round(np.random.exponential(150000), 2)
        else:
            balance = round(np.random.exponential(50000), 2)

        open_date = random_date(date(2015, 1, 1), date(2024, 1, 1))
        status    = random.choices(
            ["Active", "Dormant", "Closed"],
            weights=[0.82, 0.12, 0.06]
        )[0]

        rows.append({
            "customer_id":   cid,
            "account_number": generate_account_number(cid, seq[cid]),
            "account_type":  acc_type,
            "balance":       max(0, balance),
            "interest_rate": random.uniform(0.03, 0.07),
            "open_date":     open_date,
            "close_date":    random_date(open_date, date(2024, 12, 31)) if status == "Closed" else None,
            "status":        status,
            "branch_id":     random.choice(branch_ids),
        })
    return pd.DataFrame(rows)


# ── 4. TRANSACTIONS ──────────────────────────────────────────────────────────
def generate_transactions(account_ids: List[int], account_balances: dict) -> pd.DataFrame:
    rows        = []
    ref_set     = set()
    balances    = dict(account_balances)   # mutable copy

    for _ in range(N_TRANSACTIONS):
        acc_id   = random.choice(account_ids)
        txn_type = random.choices(TXN_TYPES, weights=[0.25, 0.35, 0.15, 0.12, 0.08, 0.05])[0]
        channel  = random.choices(TXN_CHANNELS, weights=[0.1, 0.2, 0.3, 0.25, 0.1, 0.05])[0]

        current_balance = balances.get(acc_id, 10000)

        # Amount follows lognormal (most small, some large)
        amount = round(np.random.lognormal(mean=9.5, sigma=1.2), 2)
        amount = max(10, min(amount, 2000000))

        # Rare fraud spike: 2% chance of unusually large transaction
        is_fraud_candidate = random.random() < 0.02
        if is_fraud_candidate:
            amount = round(random.uniform(800000, 2000000), 2)

        # Adjust balance
        if txn_type in ("Credit", "Transfer"):
            new_balance = current_balance + amount
        else:
            new_balance = current_balance - amount
            if new_balance < -50000:
                new_balance = current_balance + amount   # flip to credit if overdraft too deep
                txn_type    = "Credit"

        balances[acc_id] = new_balance

        # Generate unique reference
        ref = generate_ref_no()
        while ref in ref_set:
            ref = generate_ref_no()
        ref_set.add(ref)

        txn_date = fake.date_time_between(start_date="-3y", end_date="now")

        rows.append({
            "account_id":       acc_id,
            "transaction_date": txn_date,
            "transaction_type": txn_type,
            "amount":           amount,
            "balance_after":    round(new_balance, 2),
            "description":      fake.sentence(nb_words=4),
            "channel":          channel,
            "reference_no":     ref,
            "is_flagged":       is_fraud_candidate or amount > 500000,
        })

    return pd.DataFrame(rows)


# ── 5. LOANS ─────────────────────────────────────────────────────────────────
def generate_loans(customer_ids: List[int], branch_ids: List[int],
                   customer_incomes: dict, customer_credit: dict) -> pd.DataFrame:
    rows = []
    for _ in range(N_LOANS):
        cid         = random.choice(customer_ids)
        loan_type   = random.choice(LOAN_TYPES)
        rate        = LOAN_RATES[loan_type] + random.uniform(-0.01, 0.02)
        tenure_min, tenure_max = LOAN_TENURES[loan_type]
        tenure      = random.randint(tenure_min, tenure_max)

        # Principal correlated with income
        income      = customer_incomes.get(cid, 800000)
        max_loan    = income * random.uniform(3, 8)
        principal   = round(random.uniform(50000, max_loan), -3)
        principal   = min(principal, 15000000)

        # EMI
        r           = rate / 12
        emi         = round(principal * r * (1+r)**tenure / ((1+r)**tenure - 1), 2)

        disburse    = random_date(date(2019, 1, 1), date(2023, 12, 31))
        maturity    = disburse + timedelta(days=tenure * 30)

        # Outstanding balance — partially repaid
        months_elapsed = min(tenure, (date.today() - disburse).days // 30)
        repaid_ratio   = months_elapsed / tenure
        outstanding    = round(principal * (1 - repaid_ratio * random.uniform(0.7, 1.0)), 2)
        outstanding    = max(0, outstanding)

        # Credit score affects loan status
        credit_score = customer_credit.get(cid, 650)
        if outstanding == 0:
            status = "Closed"
        elif credit_score < 550 and random.random() < 0.2:
            status = "NPA"
        elif credit_score < 600 and random.random() < 0.1:
            status = "Defaulted"
        else:
            status = "Active"

        rows.append({
            "customer_id":         cid,
            "loan_type":           loan_type,
            "principal_amount":    principal,
            "interest_rate":       round(rate, 4),
            "tenure_months":       tenure,
            "emi_amount":          emi,
            "disbursement_date":   disburse,
            "maturity_date":       maturity,
            "outstanding_balance": outstanding,
            "loan_status":         status,
            "branch_id":           random.choice(branch_ids),
        })
    return pd.DataFrame(rows)


# ── 6. LOAN PAYMENTS ─────────────────────────────────────────────────────────
def generate_loan_payments(loan_ids: List[int], loan_data: dict) -> pd.DataFrame:
    rows = []
    for loan_id in loan_ids:
        loan    = loan_data[loan_id]
        if loan["loan_status"] == "Defaulted":
            continue
        months  = random.randint(1, loan["tenure_months"] // 2)
        for m in range(months):
            pay_date    = loan["disbursement_date"] + timedelta(days=m * 30 + random.randint(0, 5))
            overdue     = max(0, random.choices([0, 0, 0, 0, random.randint(1, 120)], weights=[0.7, 0.1, 0.1, 0.05, 0.05])[0])
            penalty     = round(loan["emi_amount"] * 0.02 / 365 * overdue, 2) if overdue else 0
            rows.append({
                "loan_id":       loan_id,
                "payment_date":  pay_date,
                "amount_paid":   loan["emi_amount"] + penalty,
                "principal_paid": round(loan["emi_amount"] * 0.65, 2),
                "interest_paid": round(loan["emi_amount"] * 0.35, 2),
                "penalty":       penalty,
                "payment_mode":  random.choice(PAYMENT_MODES),
                "days_overdue":  overdue,
            })
    return pd.DataFrame(rows)


# ── LOADER ────────────────────────────────────────────────────────────────────
def load_to_db(df: pd.DataFrame, table: str, conn) -> List[int]:
    """Insert DataFrame rows into table, return generated IDs."""
    cur     = conn.cursor()
    ids     = []
    cols    = df.columns.tolist()
    placeholders = ",".join(["%s"] * len(cols))
    sql     = f"INSERT INTO {table} ({','.join(cols)}) VALUES ({placeholders}) RETURNING *"

    for _, row in df.iterrows():
        values = [None if pd.isna(v) else v for v in row]
        cur.execute(sql, values)
        result = cur.fetchone()
        # First column is always the PK
        ids.append(result[0])

    conn.commit()
    cur.close()
    print(f"  ✅ {table}: {len(ids)} rows inserted")
    return ids


def main():
    print("🏦 Banking Analytics — Synthetic Data Generator")
    print("=" * 50)

    conn = psycopg2.connect(**DB_CONFIG)

    print("\n📊 Generating data...")

    # Branches
    branches_df = generate_branches()
    branch_ids  = load_to_db(branches_df, "branches", conn)

    # Customers
    customers_df  = generate_customers(branch_ids)
    customer_ids  = load_to_db(customers_df, "customers", conn)
    income_map    = dict(zip(customer_ids, customers_df["annual_income"].tolist()))
    credit_map    = dict(zip(customer_ids, customers_df["credit_score"].tolist()))

    # Accounts
    accounts_df   = generate_accounts(customer_ids, branch_ids)
    account_ids   = load_to_db(accounts_df, "accounts", conn)
    balance_map   = dict(zip(account_ids, accounts_df["balance"].tolist()))

    # Only use active accounts for transactions
    active_mask      = accounts_df["status"] == "Active"
    active_acc_ids   = [aid for aid, act in zip(account_ids, active_mask) if act]

    # Transactions
    txns_df = generate_transactions(active_acc_ids, balance_map)
    load_to_db(txns_df, "transactions", conn)

    # Loans
    loans_df  = generate_loans(customer_ids, branch_ids, income_map, credit_map)
    loan_ids  = load_to_db(loans_df, "loans", conn)
    loan_map  = {lid: row for lid, (_, row) in zip(loan_ids, loans_df.iterrows())}

    # Loan payments
    lp_df = generate_loan_payments(loan_ids, loan_map)
    if not lp_df.empty:
        load_to_db(lp_df, "loan_payments", conn)

    conn.close()
    print("\n✅ All data generated and loaded successfully!")
    print(f"   Branches:         {len(branch_ids)}")
    print(f"   Customers:        {len(customer_ids)}")
    print(f"   Accounts:         {len(account_ids)}")
    print(f"   Transactions:     {len(txns_df)}")
    print(f"   Loans:            {len(loan_ids)}")
    print(f"   Loan Payments:    {len(lp_df)}")


if __name__ == "__main__":
    main()

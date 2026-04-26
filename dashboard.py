"""
dashboard.py
------------
Banking Analytics Dashboard — Plotly Dash
Run: python dashboard.py  →  http://localhost:8050
"""

from datetime import datetime

import dash
import dash_bootstrap_components as dbc
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
from dash import Input, Output, callback, dash_table, dcc, html
from sqlalchemy import create_engine, text

# ── DB Config ─────────────────────────────────────────────────────────────────
DB_CONFIG = {
    "host":     "localhost",
    "port":     5432,
    "database": "banking_db",
    "user":     "postgres",
    "password": "106308",   # ← change to your pgAdmin password
}

ENGINE = create_engine(
    f"postgresql+psycopg2://{DB_CONFIG['user']}:{DB_CONFIG['password']}"
    f"@{DB_CONFIG['host']}:{DB_CONFIG['port']}/{DB_CONFIG['database']}"
)


def query(sql: str) -> pd.DataFrame:
    with ENGINE.connect() as conn:
        return pd.read_sql(text(sql), conn)


# ── Load all data once at startup ─────────────────────────────────────────────
def load_all():
    data = {}

    data["kpi"] = query("""
        SELECT
            (SELECT COUNT(*) FROM customers WHERE is_active)                          AS total_customers,
            (SELECT COUNT(*) FROM accounts  WHERE status='Active')                    AS active_accounts,
            (SELECT ROUND(SUM(balance)::NUMERIC/1000000,2)
               FROM accounts WHERE status='Active')                                   AS deposits_m,
            (SELECT COUNT(*) FROM loans WHERE loan_status='Active')                   AS active_loans,
            (SELECT ROUND(SUM(outstanding_balance)::NUMERIC/1000000,2)
               FROM loans WHERE loan_status IN ('Active','NPA'))                      AS loan_book_m,
            (SELECT COUNT(*) FROM fraud_alerts WHERE status='Open')                   AS open_alerts,
            (SELECT ROUND(COUNT(CASE WHEN loan_status='NPA' THEN 1 END)::NUMERIC
                   / NULLIF(COUNT(*),0) * 100, 2) FROM loans)                         AS npa_ratio
    """)

    data["monthly_trend"] = query("""
        SELECT
            TO_CHAR(DATE_TRUNC('month', transaction_date), 'Mon YY')  AS month,
            DATE_TRUNC('month', transaction_date)                      AS month_dt,
            COUNT(*)                                                   AS txn_count,
            ROUND(SUM(amount)::NUMERIC / 1000000, 2)                   AS volume_m,
            ROUND(SUM(CASE WHEN transaction_type='Credit'
                      THEN amount ELSE 0 END)::NUMERIC / 1000000, 2)  AS credits_m,
            ROUND(SUM(CASE WHEN transaction_type='Debit'
                      THEN amount ELSE 0 END)::NUMERIC / 1000000, 2)  AS debits_m,
            COUNT(CASE WHEN is_flagged THEN 1 END)                     AS flagged
        FROM transactions
        GROUP BY DATE_TRUNC('month', transaction_date)
        ORDER BY month_dt
    """)

    data["branch_perf"] = query("""
        SELECT
            b.branch_name,
            b.region,
            b.city,
            COUNT(DISTINCT c.customer_id)               AS customers,
            ROUND(SUM(a.balance)::NUMERIC / 1000000, 2) AS deposits_m,
            COUNT(DISTINCT l.loan_id)                   AS loans
        FROM branches b
        LEFT JOIN customers c ON b.branch_id = c.branch_id AND c.is_active
        LEFT JOIN accounts  a ON b.branch_id = a.branch_id AND a.status = 'Active'
        LEFT JOIN loans     l ON b.branch_id = l.branch_id
        GROUP BY b.branch_id, b.branch_name, b.region, b.city
        ORDER BY deposits_m DESC
    """)

    data["loan_breakdown"] = query("""
        SELECT
            loan_type,
            loan_status,
            COUNT(*)                                                    AS count,
            ROUND(SUM(principal_amount)::NUMERIC    / 1000000, 2)       AS principal_m,
            ROUND(SUM(outstanding_balance)::NUMERIC / 1000000, 2)       AS outstanding_m
        FROM loans
        GROUP BY loan_type, loan_status
    """)

    data["risk_tiers"] = query("""
        SELECT
            CASE
                WHEN credit_score >= 750 THEN 'Prime (750+)'
                WHEN credit_score >= 650 THEN 'Near-Prime (650-749)'
                WHEN credit_score >= 550 THEN 'Sub-Prime (550-649)'
                ELSE 'High-Risk (<550)'
            END                                AS risk_tier,
            COUNT(*)                           AS customers,
            ROUND(AVG(annual_income)::NUMERIC) AS avg_income,
            ROUND(AVG(credit_score)::NUMERIC)  AS avg_score
        FROM customers
        WHERE is_active
        GROUP BY risk_tier
        ORDER BY avg_score DESC
    """)

    data["fraud_trend"] = query("""
        SELECT
            DATE(alert_date)                                AS alert_day,
            COUNT(*)                                        AS alerts,
            ROUND(AVG(risk_score)::NUMERIC, 1)              AS avg_risk_score,
            COUNT(CASE WHEN status = 'Resolved' THEN 1 END) AS resolved
        FROM fraud_alerts
        GROUP BY DATE(alert_date)
        ORDER BY alert_day
    """)

    data["scatter"] = query("""
        SELECT
            c.credit_score,
            ROUND(SUM(a.balance)::NUMERIC / 1000, 1) AS balance_k,
            c.annual_income / 1000                   AS income_k,
            CASE
                WHEN c.credit_score >= 750 THEN 'Prime'
                WHEN c.credit_score >= 650 THEN 'Near-Prime'
                WHEN c.credit_score >= 550 THEN 'Sub-Prime'
                ELSE 'High-Risk'
            END                                      AS risk_tier,
            b.region
        FROM customers c
        JOIN accounts a ON c.customer_id = a.customer_id AND a.status = 'Active'
        JOIN branches b ON c.branch_id   = b.branch_id
        WHERE c.is_active
        GROUP BY c.customer_id, c.credit_score, c.annual_income, b.region
        HAVING SUM(a.balance) > 0
    """)

    data["top_customers"] = query("""
        SELECT
            c.first_name || ' ' || c.last_name          AS name,
            c.credit_score,
            b.city,
            b.region,
            ROUND(SUM(a.balance)::NUMERIC / 1000, 1)    AS balance_k,
            COUNT(DISTINCT a.account_id)                AS accounts,
            c.annual_income / 1000                      AS income_k
        FROM customers c
        JOIN accounts a ON c.customer_id = a.customer_id AND a.status = 'Active'
        JOIN branches b ON c.branch_id   = b.branch_id
        WHERE c.is_active
        GROUP BY c.customer_id, name, c.credit_score, b.city, b.region, c.annual_income
        ORDER BY SUM(a.balance) DESC
        LIMIT 15
    """)

    data["channel_mix"] = query("""
        SELECT
            channel,
            transaction_type,
            COUNT(*)                                     AS txn_count,
            ROUND(SUM(amount)::NUMERIC / 1000000, 2)     AS volume_m
        FROM transactions
        WHERE channel IS NOT NULL
        GROUP BY channel, transaction_type
    """)

    return data


# ── Colour palette ────────────────────────────────────────────────────────────
PALETTE = {
    "bg":     "#0B1120",
    "card":   "#131C2E",
    "border": "#1E2D45",
    "gold":   "#D4A853",
    "teal":   "#2EC4B6",
    "red":    "#E84855",
    "blue":   "#3A86FF",
    "muted":  "#8899AA",
    "text":   "#E8EDF5",
}

# legend is NOT inside PLOTLY_THEME — each chart passes its own
# to avoid "multiple values for keyword argument 'legend'" TypeError
PLOTLY_THEME = dict(
    plot_bgcolor  = "rgba(0,0,0,0)",
    paper_bgcolor = "rgba(0,0,0,0)",
    font          = dict(family="IBM Plex Mono, monospace", color=PALETTE["text"], size=11),
    xaxis         = dict(gridcolor=PALETTE["border"], linecolor=PALETTE["border"]),
    yaxis         = dict(gridcolor=PALETTE["border"], linecolor=PALETTE["border"]),
    margin        = dict(l=40, r=20, t=40, b=40),
)

LEGEND_HIDDEN = dict(bgcolor="rgba(0,0,0,0)")
LEGEND_TOP    = dict(bgcolor="rgba(0,0,0,0)", orientation="h", y=1.12)

RISK_COLORS = {
    "Prime (750+)":         PALETTE["teal"],
    "Near-Prime (650-749)": PALETTE["blue"],
    "Sub-Prime (550-649)":  PALETTE["gold"],
    "High-Risk (<550)":     PALETTE["red"],
}

# ── App ───────────────────────────────────────────────────────────────────────
app = dash.Dash(
    __name__,
    external_stylesheets=[
        dbc.themes.BOOTSTRAP,
        "https://fonts.googleapis.com/css2?family=IBM+Plex+Mono:wght@300;400;600;700"
        "&family=IBM+Plex+Sans:wght@300;400;600&display=swap",
    ],
    title="Banking Analytics",
)

app.index_string = """<!DOCTYPE html>
<html>
<head>{%metas%}<title>{%title%}</title>{%favicon%}{%css%}
<style>
  * { box-sizing: border-box; margin: 0; }
  body { background: #0B1120; color: #E8EDF5; font-family: 'IBM Plex Sans', sans-serif; }
  ::-webkit-scrollbar { width: 6px; }
  ::-webkit-scrollbar-track { background: #0B1120; }
  ::-webkit-scrollbar-thumb { background: #1E2D45; border-radius: 3px; }
  .dash-header {
    display: flex; align-items: center; justify-content: space-between;
    padding: 20px 32px 16px; border-bottom: 1px solid #1E2D45;
    background: linear-gradient(135deg, #0B1120 60%, #0F1E38);
  }
  .dash-logo {
    font-family: 'IBM Plex Mono', monospace; font-size: 22px;
    font-weight: 700; letter-spacing: -0.5px; color: #D4A853;
  }
  .dash-sub { font-size: 11px; color: #8899AA; letter-spacing: 2px; text-transform: uppercase; }
  .kpi-card {
    background: #131C2E; border: 1px solid #1E2D45; border-radius: 10px;
    padding: 18px 20px; position: relative; overflow: hidden; transition: border-color 0.25s;
  }
  .kpi-card:hover { border-color: #D4A853; }
  .kpi-card::before { content: ''; position: absolute; top: 0; left: 0; right: 0; height: 2px; }
  .kpi-gold::before { background: #D4A853; }
  .kpi-teal::before { background: #2EC4B6; }
  .kpi-blue::before { background: #3A86FF; }
  .kpi-red::before  { background: #E84855; }
  .kpi-label {
    font-size: 9px; letter-spacing: 2.5px; text-transform: uppercase;
    color: #8899AA; font-family: 'IBM Plex Mono', monospace; margin-bottom: 6px;
  }
  .kpi-value {
    font-family: 'IBM Plex Mono', monospace; font-size: 28px;
    font-weight: 700; color: #E8EDF5; line-height: 1;
  }
  .kpi-unit { font-size: 13px; color: #8899AA; margin-left: 4px; }
  .chart-card {
    background: #131C2E; border: 1px solid #1E2D45;
    border-radius: 10px; padding: 20px; margin-bottom: 18px;
  }
  .chart-title {
    font-family: 'IBM Plex Mono', monospace; font-size: 12px; font-weight: 600;
    letter-spacing: 1.5px; text-transform: uppercase; color: #D4A853; margin-bottom: 14px;
  }
  .filter-bar {
    padding: 14px 32px; background: #0D1729; border-bottom: 1px solid #1E2D45;
    display: flex; gap: 20px; align-items: center; flex-wrap: wrap;
  }
  .filter-label {
    font-size: 10px; letter-spacing: 2px; text-transform: uppercase;
    color: #8899AA; font-family: 'IBM Plex Mono', monospace;
  }
  .main-content { padding: 20px 32px; }
</style>
</head>
<body>{%app_entry%}{%config%}{%scripts%}{%renderer%}</body>
</html>"""


# ── Layout ────────────────────────────────────────────────────────────────────
def build_layout(d: dict) -> html.Div:
    kpi = d["kpi"].iloc[0]

    return html.Div([

        html.Div([
            html.Div([
                html.Div("⬡ VAULT ANALYTICS", className="dash-logo"),
                html.Div("Banking Intelligence System · Real-time Dashboard", className="dash-sub"),
            ]),
            html.Div(id="last-updated", className="dash-sub", style={"textAlign": "right"}),
        ], className="dash-header"),

        html.Div([
            html.Span("Region:", className="filter-label"),
            dcc.Dropdown(
                id="region-filter",
                options=[{"label": r, "value": r}
                         for r in ["All", "North", "South", "East", "West", "Central"]],
                value="All", clearable=False,
                style={"width": "150px", "fontSize": "12px", "color": "#000"},
            ),
            html.Span("Loan Type:", className="filter-label"),
            dcc.Dropdown(
                id="loan-filter",
                options=[{"label": t, "value": t}
                         for t in ["All", "Home", "Personal", "Auto", "Education", "Business"]],
                value="All", clearable=False,
                style={"width": "150px", "fontSize": "12px", "color": "#000"},
            ),
            dcc.Interval(id="interval", interval=60000, n_intervals=0),
        ], className="filter-bar"),

        html.Div([
            dbc.Row([
                dbc.Col(html.Div([
                    html.Div("Total Customers", className="kpi-label"),
                    html.Span(f"{int(kpi['total_customers']):,}", className="kpi-value"),
                ], className="kpi-card kpi-gold"), width=2),
                dbc.Col(html.Div([
                    html.Div("Active Accounts", className="kpi-label"),
                    html.Span(f"{int(kpi['active_accounts']):,}", className="kpi-value"),
                ], className="kpi-card kpi-teal"), width=2),
                dbc.Col(html.Div([
                    html.Div("Total Deposits", className="kpi-label"),
                    html.Span(f"₹{kpi['deposits_m']}", className="kpi-value"),
                    html.Span("M", className="kpi-unit"),
                ], className="kpi-card kpi-gold"), width=2),
                dbc.Col(html.Div([
                    html.Div("Loan Book", className="kpi-label"),
                    html.Span(f"₹{kpi['loan_book_m']}", className="kpi-value"),
                    html.Span("M", className="kpi-unit"),
                ], className="kpi-card kpi-blue"), width=2),
                dbc.Col(html.Div([
                    html.Div("NPA Ratio", className="kpi-label"),
                    html.Span(
                        f"{kpi['npa_ratio']}%", className="kpi-value",
                        style={"color": PALETTE["red"] if float(kpi["npa_ratio"]) > 5
                               else PALETTE["teal"]},
                    ),
                ], className="kpi-card kpi-red"), width=2),
                dbc.Col(html.Div([
                    html.Div("Open Fraud Alerts", className="kpi-label"),
                    html.Span(f"{int(kpi['open_alerts']):,}", className="kpi-value",
                              style={"color": PALETTE["red"]}),
                ], className="kpi-card kpi-red"), width=2),
            ], className="g-3"),
        ], className="main-content", style={"paddingBottom": "4px"}),

        html.Div([

            dbc.Row([
                dbc.Col(html.Div([
                    html.Div("Monthly Transaction Volume", className="chart-title"),
                    dcc.Graph(id="monthly-trend", config={"displayModeBar": False}),
                ], className="chart-card"), width=8),
                dbc.Col(html.Div([
                    html.Div("Channel Mix", className="chart-title"),
                    dcc.Graph(id="channel-pie", config={"displayModeBar": False}),
                ], className="chart-card"), width=4),
            ], className="g-3"),

            dbc.Row([
                dbc.Col(html.Div([
                    html.Div("Loan Portfolio by Type & Status", className="chart-title"),
                    dcc.Graph(id="loan-bar", config={"displayModeBar": False}),
                ], className="chart-card"), width=6),
                dbc.Col(html.Div([
                    html.Div("Customer Risk Tier Distribution", className="chart-title"),
                    dcc.Graph(id="risk-donut", config={"displayModeBar": False}),
                ], className="chart-card"), width=6),
            ], className="g-3"),

            dbc.Row([
                dbc.Col(html.Div([
                    html.Div("Credit Score vs Total Balance", className="chart-title"),
                    dcc.Graph(id="scatter-plot", config={"displayModeBar": False}),
                ], className="chart-card"), width=7),
                dbc.Col(html.Div([
                    html.Div("Fraud Alert Trend", className="chart-title"),
                    dcc.Graph(id="fraud-trend", config={"displayModeBar": False}),
                ], className="chart-card"), width=5),
            ], className="g-3"),

            dbc.Row([
                dbc.Col(html.Div([
                    html.Div("Branch Performance — Deposits", className="chart-title"),
                    dcc.Graph(id="branch-chart", config={"displayModeBar": False}),
                ], className="chart-card"), width=6),
                dbc.Col(html.Div([
                    html.Div("Top 15 Customers by Balance", className="chart-title"),
                    dash_table.DataTable(
                        id="top-customers-table",
                        columns=[
                            {"name": "Name",         "id": "name"},
                            {"name": "Credit Score", "id": "credit_score"},
                            {"name": "City",         "id": "city"},
                            {"name": "Region",       "id": "region"},
                            {"name": "Balance (₹K)", "id": "balance_k"},
                            {"name": "Accounts",     "id": "accounts"},
                        ],
                        style_table={"overflowX": "auto"},
                        style_header={
                            "backgroundColor": "#0B1120",
                            "color": PALETTE["gold"],
                            "fontFamily": "IBM Plex Mono",
                            "fontWeight": "600",
                            "fontSize": "11px",
                            "border": f"1px solid {PALETTE['border']}",
                        },
                        style_cell={
                            "backgroundColor": PALETTE["card"],
                            "color": PALETTE["text"],
                            "fontFamily": "IBM Plex Mono",
                            "fontSize": "11px",
                            "border": f"1px solid {PALETTE['border']}",
                            "padding": "8px 12px",
                        },
                        style_data_conditional=[
                            {"if": {"row_index": "odd"}, "backgroundColor": "#0F1829"},
                        ],
                        page_size=10,
                    ),
                ], className="chart-card"), width=6),
            ], className="g-3"),

        ], className="main-content"),
    ])


# ── Load data ─────────────────────────────────────────────────────────────────
DATA = load_all()
app.layout = build_layout(DATA)


# ── Callbacks ─────────────────────────────────────────────────────────────────
@callback(Output("monthly-trend", "figure"), Input("region-filter", "value"))
def update_monthly(_):
    df = DATA["monthly_trend"].copy()
    df["month_dt"] = pd.to_datetime(df["month_dt"])
    df = df.sort_values("month_dt").reset_index(drop=True)
    labels = df["month_dt"].dt.strftime("%b %y").tolist()
    fig = go.Figure()
    fig.add_bar(x=labels, y=df["credits_m"].tolist(), name="Credits",
                marker_color=PALETTE["teal"], opacity=0.8)
    fig.add_bar(x=labels, y=df["debits_m"].tolist(), name="Debits",
                marker_color=PALETTE["red"], opacity=0.8)
    fig.add_scatter(x=labels, y=df["volume_m"].tolist(), name="Total Volume",
                    mode="lines+markers",
                    line=dict(color=PALETTE["gold"], width=2.5),
                    marker=dict(size=5))
    fig.update_layout(**PLOTLY_THEME, barmode="group",
                      yaxis_title="₹ Millions", legend=LEGEND_TOP)
    return fig


@callback(Output("channel-pie", "figure"), Input("region-filter", "value"))
def update_channel_pie(_):
    df = DATA["channel_mix"].groupby("channel")["volume_m"].sum().reset_index()
    fig = px.pie(df, names="channel", values="volume_m", hole=0.48,
                 color_discrete_sequence=[
                     PALETTE["gold"], PALETTE["teal"], PALETTE["blue"],
                     PALETTE["red"], "#9B5DE5", "#F15BB5"])
    fig.update_traces(textposition="outside", textinfo="label+percent", textfont_size=10)
    fig.update_layout(**PLOTLY_THEME, legend=LEGEND_HIDDEN)
    return fig


@callback(Output("loan-bar", "figure"), Input("loan-filter", "value"))
def update_loan_bar(loan_type):
    df = DATA["loan_breakdown"]
    if loan_type != "All":
        df = df[df["loan_type"] == loan_type]
    fig = px.bar(df, x="loan_type", y="outstanding_m", color="loan_status",
                 barmode="group",
                 color_discrete_map={
                     "Active":    PALETTE["teal"],
                     "Closed":    PALETTE["muted"],
                     "NPA":       PALETTE["red"],
                     "Defaulted": PALETTE["gold"],
                 },
                 labels={"outstanding_m": "Outstanding (₹M)", "loan_type": "Loan Type"})
    fig.update_layout(**PLOTLY_THEME, legend=LEGEND_HIDDEN)
    return fig


@callback(Output("risk-donut", "figure"), Input("region-filter", "value"))
def update_risk_donut(_):
    df = DATA["risk_tiers"]
    fig = px.pie(df, names="risk_tier", values="customers",
                 color="risk_tier", color_discrete_map=RISK_COLORS, hole=0.55)
    fig.update_traces(textinfo="label+value", textfont_size=10)
    fig.update_layout(**PLOTLY_THEME, legend=LEGEND_HIDDEN)
    return fig


@callback(Output("scatter-plot", "figure"), Input("region-filter", "value"))
def update_scatter(region):
    df = DATA["scatter"]
    if region != "All":
        df = df[df["region"] == region]
    fig = px.scatter(df, x="credit_score", y="balance_k",
                     color="risk_tier", size="income_k", size_max=18,
                     color_discrete_map={
                         "Prime":      PALETTE["teal"],
                         "Near-Prime": PALETTE["blue"],
                         "Sub-Prime":  PALETTE["gold"],
                         "High-Risk":  PALETTE["red"],
                     },
                     labels={"credit_score": "Credit Score", "balance_k": "Balance (₹K)"},
                     hover_data=["income_k", "region"])
    fig.update_layout(**PLOTLY_THEME, legend=LEGEND_HIDDEN)
    return fig


@callback(Output("fraud-trend", "figure"), Input("interval", "n_intervals"))
def update_fraud(_):
    df = DATA["fraud_trend"]
    if df.empty:
        return go.Figure().update_layout(**PLOTLY_THEME, legend=LEGEND_HIDDEN)
    fig = go.Figure()
    fig.add_scatter(x=df["alert_day"], y=df["alerts"],
                    mode="lines", fill="tozeroy", name="Alerts",
                    line=dict(color=PALETTE["red"], width=2),
                    fillcolor="rgba(232,72,85,0.15)")
    fig.add_scatter(x=df["alert_day"], y=df["resolved"],
                    mode="lines", name="Resolved",
                    line=dict(color=PALETTE["teal"], width=1.5, dash="dot"))
    fig.update_layout(**PLOTLY_THEME, yaxis_title="Count", legend=LEGEND_HIDDEN)
    return fig


@callback(Output("branch-chart", "figure"), Input("region-filter", "value"))
def update_branch(region):
    df = DATA["branch_perf"]
    if region != "All":
        df = df[df["region"] == region]
    df = df.sort_values("deposits_m", ascending=True).tail(12)
    fig = go.Figure(go.Bar(
        x=df["deposits_m"], y=df["branch_name"], orientation="h",
        marker=dict(
            color=df["deposits_m"],
            colorscale=[[0, "#1E2D45"], [0.5, PALETTE["blue"]], [1, PALETTE["gold"]]],
            showscale=False,
        ),
        text=df["deposits_m"].apply(lambda v: f"₹{v}M"),
        textposition="outside",
    ))
    fig.update_layout(**PLOTLY_THEME, xaxis_title="Deposits (₹M)",
                      height=400, legend=LEGEND_HIDDEN)
    return fig


@callback(Output("top-customers-table", "data"), Input("region-filter", "value"))
def update_table(region):
    df = DATA["top_customers"]
    if region != "All":
        df = df[df["region"] == region]
    return df.to_dict("records")


@callback(Output("last-updated", "children"), Input("interval", "n_intervals"))
def update_time(_):
    return f"Last updated: {datetime.now().strftime('%d %b %Y %H:%M')}"


# ── Run ───────────────────────────────────────────────────────────────────────
if __name__ == "__main__":
    app.run(debug=True, host="127.0.0.1", port=8050)
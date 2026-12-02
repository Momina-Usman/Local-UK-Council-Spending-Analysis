UK Local Council Spend Variance, Supplier Concentration & Payment Analytics
An end-to-end financial governance and business intelligence pipeline (Python → MySQL → Power BI) built to audit, reconcile, and visualise 50,000 expenditure records across six UK local councils.

1. Business Objective & Stakeholders
Local authority finance, procurement, and governance teams require a single, auditable source of truth to monitor expenditure against budget, review supplier concentration, track procurement routes, and identify data-completeness gaps.
Stakeholder	Business Need	Power BI Solution
Finance Director	Monitor recorded spend and prioritise budget variance reviews	Page 1 (Executive Overview): KPI cards, monthly spend vs. budget, council variance ranking
Service Managers	Identify departments and categories driving variance and inspect transactions	Page 2 (Council & Department): Expandable variance matrix, department trends, transaction drill-through
Procurement Team	Review supplier concentration, 'Not recorded' exposure, and procurement routes	Page 3 (Supplier & Procurement): Supplier treemap, council share %, Direct Award & funding-source mix
Governance & Data/BI	Audit payment-status pipelines, missing supplier rates, and ETL run health	Page 4 (Payment & Data Quality): Status mix, missing-supplier breakdown, latest load audit cards


2. End-to-End Pipeline Architecture
┌─────────────────────┐     ┌──────────────────────────┐     ┌───────────────────────────┐     ┌─────────────────────┐
│   Raw Source CSV    │ ──▶ │   Python ETL & Audit     │ ──▶ │  MySQL 8.0 Data Warehouse │ ──▶ │  Power BI Desktop   │
│  (50,000 rows,      │     │ • Provenance & cleaning  │     │ • stg_council_spend       │     │ • Star Schema Model │
│   14 columns)       │     │ • Hard-failure filter    │     │ • Atomic validation gate  │     │ • Explicit DAX      │
│                     │     │ • Review routing         │     │ • fact_council_spend      │     │ • 4 Stakeholder Pages │
└─────────────────────┘     └──────────────────────────┘     │ • 4 Reconciliation Views  │     │ • Drill-through     │
                                                             └───────────────────────────┘     └─────────────────────┘
Repository Structure
├── data/
│   └── Local_Council_Spending_50000_rows.csv   # Immutable raw source extract
├── python/
│   └── council_spend_etl.ipynb                 # Data profiling, cleansing, exception routing & MySQL loader
├── sql/
│   ├── 01_schema_and_tables.sql                # Staging, Fact, Dimensions, Audit & Evidence tables
│   ├── 02_stored_procedure_promote.sql         # Atomic validation gate & full-refresh promotion
│   └── 03_analytical_views.sql                 # 4 stakeholder reporting & reconciliation views
├── powerbi/
│   ├── Council_Spending_Analytics.pbix         # Star-schema semantic model & 4-page interactive report
│   ├── Screenshots/                            # Page & drill-through evidence
│   └── Exports/                                # PDF report export
└── documentation/
    ├── Metric_Dictionary.md                    # Formal metric definitions & status inclusion rules
    └── Executive_Insight_Readout.md            # Quantified findings, limitations & follow-up actions

3. Financial Business Rules & Metric Definitions
Payment-Status Inclusion Rule
Payment Status	Recorded Spend	Paid Spend	Pending Spend	Cancelled Value
Paid	Included	Included	Excluded	Excluded
Approved	Included	Excluded	Included	Excluded
Pending	Included	Excluded	Included	Excluded
Under Review	Included	Excluded	Included	Excluded
Cancelled	Excluded	Excluded	Excluded	Reported separately

    • Recorded Spend: Sum of actual_spend_gbp for Paid, Approved, Pending, and Under Review transactions (Cancelled excluded).
    • Budget Variance (£ / %): Recorded Spend − Total Budget (calculated strictly on Recorded rows; positive = overspend, negative = underspend).
    • Supplier Share of Council %: Supplier Recorded Spend ÷ Council Recorded Spend (denominator removes the supplier filter while preserving active council, date, and category filters).

4. Data Quality & End-to-End Reconciliation Evidence
Every run enforces strict row-count and monetary reconciliation across Python, MySQL, and Power BI:
Pipeline Stage	Metric / Outcome	Verified Count / Value	Status
Raw Input	Total source CSV rows	50,000	Immutable
Python Quarantine	Rejected rows (INVALID_TRANSACTION_DATE)	180	Quarantined (rejected_council_spend.csv)
Python Review	Negative spend rows (actual_spend_gbp < 0)	250	Routed to Finance (review_council_spend.csv)
Accepted Load	Validated rows promoted to fact_council_spend	49,570	50,000 = 49,570 + 180 + 250 (Exact Match)
Recorded Subset	Active non-cancelled transactions (Is_Recorded = 1)	39,834	9,736 Cancelled rows isolated
Financial Control	Total Recorded Spend (GBP)	£494,674,327.33	Reconciled across Python, SQL & Power BI


5. Key Quantified Insights & Governance Notes
    1. Portfolio-Wide Underspend (-£23.94M / -4.62%): Across 39,834 recorded transactions, total recorded spend was £494.67M against a £518.62M comparable budget. Northbridge Borough recorded the largest variance (-£5.04M, -5.60%), followed by Southmoor Council (-£4.65M, -4.95%).
    2. Housing & Maintenance Variance Concentration: Greenvale Council accounted for the top three largest category variances—led by Housing – Grants (-£446,727.43, -19.54%, 87 transactions)—while Maintenance appeared in three of the top five largest variances across Greenvale, Eastford, and Northbridge.
    3. Direct Award Procurement Reliance: Greenvale Council recorded the highest Direct Award share at 23.02% of recorded spend (£80.41M), compared to 17.48% in Eastford Council (£82.45M).
    4. Unsettled Commitments & Cancelled Volume: Pending/Approved/Under Review commitments represent 16.26%–21.04% of gross accepted value across councils (highest in Eastford Council at 21.04%), while Cancelled transactions represent 16.85%–23.06% (highest in Greenvale Council at 23.06%).
    5. Supplier Metadata Completeness: Missing suppliers were retained as 'Not recorded' rather than dropped, representing 1.14%–1.59% of accepted transactions (highest transaction rate in Westhaven Council at 1.59%; highest spend share in Eastford Council at 2.20%).
Governance Disclaimer: This dataset is synthetic and built for financial analytics demonstration. Elevated supplier concentration, Direct Award shares, and negative values are review signals only—not proof of non-compliance—and require contract, service-delivery, and procurement-justification context before drawing operational conclusions.

6. How to Reproduce & Refresh
    1. Database Setup (MySQL 8.0+):
        ◦ Execute sql/01_schema_and_tables.sql, sql/02_stored_procedure_promote.sql, and sql/03_analytical_views.sql inside your council_analysis schema.
    2. Python ETL Execution:
        ◦ Install dependencies: pip install pandas numpy sqlalchemy pymysql cryptography
        ◦ Update the MySQL credentials in python/council_spend_etl.ipynb and run all cells to profile the CSV, export exception files, populate stg_council_spend, and execute CALL sp_validate_and_promote_spend(...).
    3. Power BI Refresh:
        ◦ Open powerbi/Council_Spending_Analytics.pbix in Power BI Desktop.
        ◦ Configure MySQL credentials under File → Options and settings → Data source settings and click Refresh.

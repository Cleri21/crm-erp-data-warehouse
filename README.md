# Sales Data Warehouse on PostgreSQL

![PostgreSQL](https://img.shields.io/badge/PostgreSQL-13%2B-4169E1?style=flat-square&logo=postgresql&logoColor=white)
![Python](https://img.shields.io/badge/Python-3.9%2B-3776AB?style=flat-square&logo=python&logoColor=white)
![Quality checks](https://img.shields.io/badge/quality%20checks-21%20passed-2EA043?style=flat-square)
![License](https://img.shields.io/badge/license-MIT-lightgrey?style=flat-square)

An end-to-end data warehouse built on PostgreSQL. Raw CSV exports from a **CRM** and an **ERP**
system are loaded, cleaned, joined into a **star schema** and checked for quality, all with a
single command.

```powershell
python etl/run_pipeline.py
```

| | |
|:--|:--|
| **Source data** | 6 CSV files, 116,294 rows |
| **Result** | 18,484 customers · 295 products · 60,398 sales lines · 27,659 orders (Dec 2010 – Jan 2014) |
| **Data quality** | 17 issues found and fixed · 22 automated checks |
| **Runtime** | about 2 seconds for a full rebuild |

---

## Contents

- [Architecture](#architecture)
- [Data model](#data-model)
- [Data quality: issues found and how they were fixed](#data-quality-issues-found-and-how-they-were-fixed)
- [Getting started](#getting-started)
- [Analytics](#analytics)
- [Project structure](#project-structure)
- [Tech stack](#tech-stack)
- [Credits](#credits)

---

## Architecture

The warehouse follows the **medallion architecture**: data moves through three layers, each in its
own PostgreSQL schema.

```mermaid
flowchart LR
    subgraph SRC["Sources (CSV)"]
        CRM["CRM<br/>customers · products · sales"]
        ERP["ERP<br/>birthdates · locations · categories"]
    end

    subgraph DWH["PostgreSQL: datawarehouse"]
        direction LR
        B[("Bronze<br/>raw tables")]
        S[("Silver<br/>cleaned tables")]
        G[("Gold<br/>star schema views")]
    end

    CRM -- "COPY FROM STDIN<br/>(Python)" --> B
    ERP -- "COPY FROM STDIN<br/>(Python)" --> B
    B -- "CALL silver.load_silver()" --> S
    S -- "SQL views" --> G
    G --> A["Analytics queries<br/>BI tools"]
    S -. "quality checks" .-> Q{{"04_tests"}}
    G -. "quality checks" .-> Q
```

| Layer | Purpose | Object type | Load method | Transformations |
|:--|:--|:--|:--|:--|
| **Bronze** | Keep the source data exactly as delivered, for traceability and debugging | Tables | Full load (truncate + insert) | None |
| **Silver** | Clean, standardize and deduplicate | Tables, with a `dwh_create_date` audit column | Full load (truncate + insert) | Cleansing, standardization, derived columns |
| **Gold** | Business-ready model for reporting | Views | None (always current) | Integration of CRM and ERP, surrogate keys, star schema |

### Data lineage

Each source table keeps its name through bronze and silver; gold combines them into business entities.

```mermaid
flowchart LR
    subgraph Bronze
        b1[crm_sales_details]
        b2[crm_cust_info]
        b3[crm_prd_info]
        b4[erp_cust_az12]
        b5[erp_loc_a101]
        b6[erp_px_cat_g1v2]
    end
    subgraph Silver
        s1[crm_sales_details]
        s2[crm_cust_info]
        s3[crm_prd_info]
        s4[erp_cust_az12]
        s5[erp_loc_a101]
        s6[erp_px_cat_g1v2]
    end
    subgraph Gold
        f[fact_sales]
        dc[dim_customers]
        dp[dim_products]
    end
    b1 --> s1 --> f
    b2 --> s2 --> dc
    b3 --> s3 --> dp
    b4 --> s4 --> dc
    b5 --> s5 --> dc
    b6 --> s6 --> dp
```

### How the sources fit together

The two systems describe the same customers and products with different keys. Silver aligns the
keys so they can be joined:

| Join | CRM side | ERP side | Fix applied in silver |
|:--|:--|:--|:--|
| Customer → birthdate & gender | `crm_cust_info.cst_key` = `AW00011000` | `erp_cust_az12.cid` = `NASAW00011000` | Strip the `NAS` prefix |
| Customer → country | `crm_cust_info.cst_key` = `AW00011000` | `erp_loc_a101.cid` = `AW-00011000` | Remove the dash |
| Product → category | `crm_prd_info.prd_key` = `CO-RF-FR-R92B-58` | `erp_px_cat_g1v2.id` = `CO_RF` | First 5 characters, `-` → `_` |
| Sale → product / customer | `crm_sales_details.sls_prd_key`, `sls_cust_id` | (CRM only) | Product key = `prd_key` from character 7 on |

---

## Data model

Gold is a star schema: one fact table of sales lines and two dimensions.

```mermaid
erDiagram
    dim_customers ||--o{ fact_sales : "customer_key"
    dim_products  ||--o{ fact_sales : "product_key"

    dim_customers {
        bigint  customer_key PK
        int     customer_id
        varchar customer_number
        varchar first_name
        varchar last_name
        varchar country
        varchar marital_status
        varchar gender
        date    birthdate
        date    create_date
    }
    dim_products {
        bigint  product_key PK
        int     product_id
        varchar product_number
        varchar product_name
        varchar category_id
        varchar category
        varchar subcategory
        varchar maintenance
        int     cost
        varchar product_line
        date    start_date
    }
    fact_sales {
        varchar order_number
        bigint  product_key FK
        bigint  customer_key FK
        date    order_date
        date    shipping_date
        date    due_date
        int     sales_amount
        int     quantity
        int     price
    }
```

Every column is described in the [data catalog](02_docs/data_catalog.md).

---

## Data quality: issues found and how they were fixed

Profiling the source files turned up the problems below. Every fix is in
[`silver.load_silver()`](03_scripts/silver/proc_load_silver.sql).

<details open>
<summary><b>CRM</b></summary>

| Table | Issue found | Fix |
|:--|:--|:--|
| `crm_cust_info` | 4 rows have no customer ID | Dropped: they can't be joined to anything. |
| `crm_cust_info` | 5 customer IDs appear more than once | Kept the most recent record per customer (latest `cst_create_date`). |
| `crm_cust_info` | 29 rows have leading/trailing spaces in names | `TRIM()` on first and last name. |
| `crm_cust_info` | Marital status and gender stored as codes (`S`/`M`, `F`/`M`), some blank | Mapped to `Single`/`Married`, `Female`/`Male`, `n/a` for anything else. |
| `crm_prd_info` | `prd_key` mixes category and product key (`CO-RF-FR-R92B-58`) | Split into `cat_id` and `prd_key`. |
| `crm_prd_info` | 2 products have no cost | Set to `0`. |
| `crm_prd_info` | Product line codes have trailing spaces (`'R '`), some blank | Mapped to `Road`, `Mountain`, `Touring`, `Other Sales`, `n/a`. |
| `crm_prd_info` | 200 rows end before they start | End date recomputed as the day before the next version's start date, so price history doesn't overlap. |
| `crm_sales_details` | Dates stored as integers (`20101229`); 19 are `0` or the wrong length | Converted to `DATE`; invalid values become `NULL`. |
| `crm_sales_details` | 23 sales amounts missing, negative or not equal to quantity × price | Recalculated as `quantity × |price|`. |
| `crm_sales_details` | 12 prices missing or negative | Derived as `sales / quantity`. |

</details>

<details open>
<summary><b>ERP</b></summary>

| Table | Issue found | Fix |
|:--|:--|:--|
| `erp_cust_az12` | 11,042 IDs carry an extra `NAS` prefix | Prefix removed to match the CRM. |
| `erp_cust_az12` | 16 birthdates in the future | Set to `NULL`. |
| `erp_cust_az12` | Gender spelled many ways (`F`, `Female`, `M `, blanks) | Normalized to `Female`/`Male`/`n/a`. |
| `erp_loc_a101` | IDs contain a dash (`AW-00011000`) | Dash removed. |
| `erp_loc_a101` | Countries as codes and names (`DE`, `US`, `USA`) or blank | Standardized to `Germany`, `United States`, `n/a`. |
| `erp_px_cat_g1v2` | No issues | Loaded as is. |

</details>

**Known and left alone on purpose**

- **15 birthdates before 1924.** Unlikely but possible, and there's no better value to put in their
  place. The quality checks report them as a warning.
- **7 products without a category.** Their category code (e.g. `CO_PE`) doesn't exist in the ERP
  category table, so `category` is `NULL`.
- **Accented characters lost in the source.** Names such as `Jos�` arrive with the Unicode
  replacement character in the CRM export itself, so the original letters can't be recovered.

### Automated quality checks

[`04_tests/`](04_tests) holds 22 checks covering keys, whitespace, allowed values, date order,
`sales = quantity × price`, and fact-to-dimension integrity. Each check is a query that should
return **no rows**, tagged with a severity:

```sql
-- @check: crm_cust_info - cst_id is not null and unique
-- @severity: error
SELECT cst_id, COUNT(*) FROM silver.crm_cust_info
GROUP BY cst_id HAVING COUNT(*) > 1 OR cst_id IS NULL;
```

If an `error` check returns rows, the pipeline fails with exit code 1; a `warn` check is only
logged. The files are plain SQL too, so you can run them in psql or pgAdmin.

---

## Getting started

### Prerequisites

- **PostgreSQL 13+**: on Windows, use the installer from
  [postgresql.org/download](https://www.postgresql.org/download/windows/). Keep the default port
  (5432), keep pgAdmin and the command line tools, and note the password you set for the
  `postgres` user.
- **Python 3.9+**

### 1. Install the Python dependencies

```powershell
python -m venv .venv
.\.venv\Scripts\activate            # macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
```

### 2. Configure the connection

```powershell
copy .env.example .env              # macOS/Linux: cp .env.example .env
```

Open `.env` and set `PGPASSWORD` to your `postgres` password. `.env` is git-ignored, so your
credentials stay local.

### 3. Run the pipeline

```powershell
python etl/run_pipeline.py            # create or refresh the warehouse
python etl/run_pipeline.py --reset    # drop and rebuild the database from scratch
```

The pipeline creates the `datawarehouse` database if needed and logs every step to the console
and to `logs/pipeline.log`:

```text
STEP: 3. Load bronze (CSV -> bronze via COPY FROM STDIN)
  bronze.crm_cust_info            18494 rows    0.05s  <- 01_datasets/source_crm/cust_info.csv
  bronze.crm_sales_details        60398 rows    0.06s  <- 01_datasets/source_crm/sales_details.csv
  ...
STEP: 4. Load silver (CALL silver.load_silver())
  [db] >> silver.crm_cust_info: 18484 rows in 0.08 seconds
  ...
STEP: 6. Quality checks
  PASS  crm_cust_info - cst_id is not null and unique
  ...
  WARN  erp_cust_az12 - birthdates before 1924 (very old customers): 15 row(s)
  checks: 21 passed, 1 warnings, 0 failed
Pipeline finished successfully in 2.44s
```

<details>
<summary><b>Running the SQL by hand instead (optional)</b></summary>

```text
psql -U postgres -d postgres -f 03_scripts/init_database.sql
```

Then, connected to `datawarehouse`, run the scripts in this order:
`bronze/ddl_bronze.sql`, `silver/ddl_silver.sql`, `bronze/proc_load_bronze.sql`,
`silver/proc_load_silver.sql`, and:

```sql
CALL bronze.load_bronze('C:/path/to/01_datasets');
CALL silver.load_silver();
```

Finally run `gold/ddl_gold.sql`.

`bronze.load_bronze()` uses server-side `COPY`, so the PostgreSQL service account must be able
to read the CSV files, and your role needs superuser or `pg_read_server_files`. If you get
*permission denied*, use the Python pipeline: it streams the files from the client instead.

</details>

---

## Analytics

[`05_analytics/`](05_analytics) answers business questions on top of the gold layer. Open any file
in psql, pgAdmin or DBeaver.

| File | Question |
|:--|:--|
| [`01_top_products.sql`](05_analytics/01_top_products.sql) | Which products earn the most, overall and per category? |
| [`02_revenue_by_country.sql`](05_analytics/02_revenue_by_country.sql) | Revenue, customers and average order value per country |
| [`03_monthly_sales_trend.sql`](05_analytics/03_monthly_sales_trend.sql) | Monthly revenue with a running total and 3-month moving average |
| [`04_customer_segments.sql`](05_analytics/04_customer_segments.sql) | VIP / Regular / New customers by purchase history and spend |
| [`05_yoy_growth.sql`](05_analytics/05_yoy_growth.sql) | Year-over-year revenue growth, overall and per category |

### Highlights

- **Bikes drive the business.** The top 10 products are all Mountain-200 and Road-150 bikes;
  the best seller, *Mountain-200 Black 46*, alone brings in 4.7% of revenue.
- **Two markets, 62% of revenue.** The United States (31.2%) and Australia (30.9%) lead.
  Australians spend more per order (1,349 vs 993).
- **A small VIP group matters.** VIP customers (12+ months of history and over 5,000 spent) are
  8.8% of customers but 35.9% of revenue.
- **2013 was the breakout year.** Revenue nearly tripled (+180%) over 2012, as the order count
  jumped from 3,269 to 21,287.

---

## Project structure

```text
├── 01_datasets/
│   ├── source_crm/            cust_info.csv, prd_info.csv, sales_details.csv
│   └── source_erp/            CUST_AZ12.csv, LOC_A101.csv, PX_CAT_G1V2.csv
├── 02_docs/
│   ├── data_catalog.md        every gold column, with types and meaning
│   ├── naming_conventions.md  naming rules for schemas, tables, columns
│   └── requirements.md        project goals
├── 03_scripts/
│   ├── init_database.sql      creates the database and schemas (psql)
│   ├── bronze/                bronze tables + bronze.load_bronze()
│   ├── silver/                silver tables + silver.load_silver()
│   └── gold/                  star schema views
├── 04_tests/                  silver and gold quality checks
├── 05_analytics/              business questions in SQL
├── etl/run_pipeline.py        runs the whole pipeline end to end
├── requirements.txt           Python dependencies
├── .env.example               connection settings template
└── LICENSE
```

---

## Tech stack

| Area | Tools |
|:--|:--|
| Database | PostgreSQL: schemas, PL/pgSQL procedures, views, window functions |
| Pipeline | Python 3, psycopg2 (`copy_expert` for bulk loading), python-dotenv |
| Modeling | Medallion architecture, star schema, surrogate keys |
| Docs | Markdown, Mermaid diagrams |

---

## Credits

Architecture inspired by DataWithBaraa's SQL Data Warehouse project (MIT License).
This version ports it from SQL Server to PostgreSQL and adds the Python pipeline, automated
quality checks and the analytics queries.

Released under the [MIT License](LICENSE).

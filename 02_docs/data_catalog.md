# Data Catalog: Gold Layer

The gold layer is the business-facing part of the warehouse: a star schema of two dimensions and
one fact, implemented as views in the `gold` schema on top of the silver tables. Data types are
the PostgreSQL types as reported by `information_schema.columns`.

---

## gold.dim_customers

**Purpose:** One row per customer, combining CRM customer details with ERP birthdate and country.
**Grain:** one row per `customer_id` (18,484 rows).

| Column | Data type | Description |
|:--|:--|:--|
| customer_key | BIGINT | Surrogate key generated in the view (`ROW_NUMBER()`); joins to `fact_sales.customer_key`. |
| customer_id | INTEGER | Numeric customer ID from the CRM. |
| customer_number | VARCHAR(50) | Alphanumeric customer code (e.g. `AW00011000`); used to join the ERP tables. |
| first_name | VARCHAR(50) | First name, trimmed. |
| last_name | VARCHAR(50) | Last name, trimmed. |
| country | VARCHAR(50) | Country of residence from the ERP (e.g. `Australia`); `n/a` if unknown. |
| marital_status | VARCHAR(50) | `Married`, `Single` or `n/a`. |
| gender | VARCHAR | `Male`, `Female` or `n/a`. Taken from the CRM; falls back to the ERP when the CRM has no value. |
| birthdate | DATE | Date of birth from the ERP; `NULL` if missing or in the future. |
| create_date | DATE | Date the customer record was created in the CRM. |

---

## gold.dim_products

**Purpose:** Current product catalog with category information.
**Grain:** one row per current product (295 rows). Historical product versions (rows with an
end date) are filtered out.

| Column | Data type | Description |
|:--|:--|:--|
| product_key | BIGINT | Surrogate key generated in the view; joins to `fact_sales.product_key`. |
| product_id | INTEGER | Numeric product ID from the CRM. |
| product_number | VARCHAR(50) | Product code (e.g. `BK-R93R-62`); used to join the sales data. |
| product_name | VARCHAR(50) | Descriptive name including type, color and size (e.g. `Mountain-200 Black- 46`). |
| category_id | VARCHAR(50) | Category code derived from the CRM product key (e.g. `BI_RB`); joins the ERP category table. |
| category | VARCHAR(50) | High-level category: `Bikes`, `Components`, `Clothing`, `Accessories`. `NULL` for 7 products whose category code is missing from the ERP category table. |
| subcategory | VARCHAR(50) | More detailed product type within the category (e.g. `Road Bikes`). |
| maintenance | VARCHAR(50) | Whether the product needs maintenance: `Yes` or `No`. |
| cost | INTEGER | Product cost in whole currency units; `0` when the source had no cost. |
| product_line | VARCHAR(50) | `Road`, `Mountain`, `Touring`, `Other Sales` or `n/a`. |
| start_date | DATE | Date this version of the product became available. |

---

## gold.fact_sales

**Purpose:** Sales order lines for analysis.
**Grain:** one row per order line (60,398 rows).

| Column | Data type | Description |
|:--|:--|:--|
| order_number | VARCHAR(50) | Sales order ID (e.g. `SO54496`). An order can have several lines. |
| product_key | BIGINT | Foreign key to `dim_products.product_key`. |
| customer_key | BIGINT | Foreign key to `dim_customers.customer_key`. |
| order_date | DATE | Date the order was placed; `NULL` for 19 lines whose source date was invalid. |
| shipping_date | DATE | Date the order was shipped. |
| due_date | DATE | Date payment was due. |
| sales_amount | INTEGER | Line total in whole currency units; always equals `quantity * price`. |
| quantity | INTEGER | Units ordered. |
| price | INTEGER | Price per unit in whole currency units. |

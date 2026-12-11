/*
===============================================================================
Quality Checks: Gold Layer (PostgreSQL)
===============================================================================
Script Purpose:
    Validates the integrity of the gold layer star schema:
    - Uniqueness of surrogate keys in the dimensions.
    - Referential integrity between the fact and the dimensions.

Format:
    Same as quality_checks_silver.sql: '-- @check:' and '-- @severity:'
    headers, and a check passes when its query returns NO rows.
===============================================================================
*/

-- ====================================================================
-- gold.dim_customers
-- ====================================================================

-- @check: dim_customers - customer_key is unique
-- @severity: error
SELECT
    customer_key,
    COUNT(*) AS duplicate_count
FROM gold.dim_customers
GROUP BY customer_key
HAVING COUNT(*) > 1;

-- ====================================================================
-- gold.dim_products
-- ====================================================================

-- @check: dim_products - product_key is unique
-- @severity: error
SELECT
    product_key,
    COUNT(*) AS duplicate_count
FROM gold.dim_products
GROUP BY product_key
HAVING COUNT(*) > 1;

-- ====================================================================
-- gold.fact_sales
-- ====================================================================

-- @check: fact_sales - every sale links to a customer and a product
-- @severity: error
SELECT
    f.*
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c
    ON c.customer_key = f.customer_key
LEFT JOIN gold.dim_products p
    ON p.product_key = f.product_key
WHERE p.product_key IS NULL OR c.customer_key IS NULL;

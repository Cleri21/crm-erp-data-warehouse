/*
===============================================================================
Quality Checks: Silver Layer (PostgreSQL)
===============================================================================
Script Purpose:
    Checks the 'silver' layer for consistency, accuracy and standardization:
    - Null or duplicate primary keys.
    - Unwanted spaces in string fields.
    - Data standardization and consistency.
    - Invalid date ranges and orders.
    - Data consistency between related fields.

Format:
    Every check starts with two comment lines read by etl/run_pipeline.py:
        -- @check: <name>
        -- @severity: error | warn
    A check passes when its query returns NO rows.
      error -> a failing check fails the pipeline.
      warn  -> rows are reported, the pipeline continues.
    The file is also plain SQL: run it in psql or pgAdmin and read each result.
===============================================================================
*/

-- ====================================================================
-- silver.crm_cust_info
-- ====================================================================

-- @check: crm_cust_info - cst_id is not null and unique
-- @severity: error
SELECT
    cst_id,
    COUNT(*)
FROM silver.crm_cust_info
GROUP BY cst_id
HAVING COUNT(*) > 1 OR cst_id IS NULL;

-- @check: crm_cust_info - no leading/trailing spaces in keys and names
-- @severity: error
SELECT
    cst_key, cst_firstname, cst_lastname
FROM silver.crm_cust_info
WHERE cst_key != TRIM(cst_key)
   OR cst_firstname != TRIM(cst_firstname)
   OR cst_lastname != TRIM(cst_lastname);

-- @check: crm_cust_info - marital status is standardized
-- @severity: error
SELECT DISTINCT
    cst_marital_status
FROM silver.crm_cust_info
WHERE cst_marital_status NOT IN ('Single', 'Married', 'n/a')
   OR cst_marital_status IS NULL;

-- @check: crm_cust_info - gender is standardized
-- @severity: error
SELECT DISTINCT
    cst_gndr
FROM silver.crm_cust_info
WHERE cst_gndr NOT IN ('Female', 'Male', 'n/a')
   OR cst_gndr IS NULL;

-- ====================================================================
-- silver.crm_prd_info
-- ====================================================================

-- @check: crm_prd_info - prd_id is not null and unique
-- @severity: error
SELECT
    prd_id,
    COUNT(*)
FROM silver.crm_prd_info
GROUP BY prd_id
HAVING COUNT(*) > 1 OR prd_id IS NULL;

-- @check: crm_prd_info - no leading/trailing spaces in product name
-- @severity: error
SELECT
    prd_nm
FROM silver.crm_prd_info
WHERE prd_nm != TRIM(prd_nm);

-- @check: crm_prd_info - cost is not null or negative
-- @severity: error
SELECT
    prd_cost
FROM silver.crm_prd_info
WHERE prd_cost < 0 OR prd_cost IS NULL;

-- @check: crm_prd_info - product line is standardized
-- @severity: error
SELECT DISTINCT
    prd_line
FROM silver.crm_prd_info
WHERE prd_line NOT IN ('Mountain', 'Road', 'Other Sales', 'Touring', 'n/a')
   OR prd_line IS NULL;

-- @check: crm_prd_info - end date is not before start date
-- @severity: error
SELECT
    *
FROM silver.crm_prd_info
WHERE prd_end_dt < prd_start_dt;

-- ====================================================================
-- silver.crm_sales_details
-- ====================================================================

-- @check: crm_sales_details - dates are within a plausible range
-- @severity: error
-- The T-SQL version profiled the raw integers in bronze. Silver stores real
-- DATE values, so here we check the result of the conversion instead.
SELECT
    sls_ord_num, sls_order_dt, sls_ship_dt, sls_due_dt
FROM silver.crm_sales_details
WHERE sls_order_dt NOT BETWEEN DATE '1900-01-01' AND DATE '2050-01-01'
   OR sls_ship_dt  NOT BETWEEN DATE '1900-01-01' AND DATE '2050-01-01'
   OR sls_due_dt   NOT BETWEEN DATE '1900-01-01' AND DATE '2050-01-01';

-- @check: crm_sales_details - order date is not after ship/due date
-- @severity: error
SELECT
    *
FROM silver.crm_sales_details
WHERE sls_order_dt > sls_ship_dt
   OR sls_order_dt > sls_due_dt;

-- @check: crm_sales_details - sales = quantity * price, all positive
-- @severity: error
SELECT DISTINCT
    sls_sales,
    sls_quantity,
    sls_price
FROM silver.crm_sales_details
WHERE sls_sales != sls_quantity * sls_price
   OR sls_sales IS NULL
   OR sls_quantity IS NULL
   OR sls_price IS NULL
   OR sls_sales <= 0
   OR sls_quantity <= 0
   OR sls_price <= 0
ORDER BY sls_sales, sls_quantity, sls_price;

-- ====================================================================
-- silver.erp_cust_az12
-- ====================================================================

-- @check: erp_cust_az12 - no birthdates in the future
-- @severity: error
SELECT DISTINCT
    bdate
FROM silver.erp_cust_az12
WHERE bdate > NOW();

-- @check: erp_cust_az12 - birthdates before 1924 (very old customers)
-- @severity: warn
-- The cleaning rules keep these dates on purpose: they are unusual but not
-- impossible, and there is no better value to replace them with.
SELECT DISTINCT
    bdate
FROM silver.erp_cust_az12
WHERE bdate < DATE '1924-01-01';

-- @check: erp_cust_az12 - gender is standardized
-- @severity: error
SELECT DISTINCT
    gen
FROM silver.erp_cust_az12
WHERE gen NOT IN ('Female', 'Male', 'n/a')
   OR gen IS NULL;

-- ====================================================================
-- silver.erp_loc_a101
-- ====================================================================

-- @check: erp_loc_a101 - country names are standardized (no codes or blanks)
-- @severity: error
SELECT DISTINCT
    cntry
FROM silver.erp_loc_a101
WHERE cntry IS NULL
   OR cntry != TRIM(cntry)
   OR cntry IN ('', 'DE', 'US', 'USA')
ORDER BY cntry;

-- @check: erp_loc_a101 - customer id has no dashes
-- @severity: error
SELECT
    cid
FROM silver.erp_loc_a101
WHERE cid LIKE '%-%';

-- ====================================================================
-- silver.erp_px_cat_g1v2
-- ====================================================================

-- @check: erp_px_cat_g1v2 - no leading/trailing spaces
-- @severity: error
SELECT
    *
FROM silver.erp_px_cat_g1v2
WHERE cat != TRIM(cat)
   OR subcat != TRIM(subcat)
   OR maintenance != TRIM(maintenance);

-- @check: erp_px_cat_g1v2 - maintenance flag is Yes/No
-- @severity: error
SELECT DISTINCT
    maintenance
FROM silver.erp_px_cat_g1v2
WHERE maintenance NOT IN ('Yes', 'No')
   OR maintenance IS NULL;

/*
===============================================================================
Stored Procedure: Load Silver Layer (Bronze -> Silver), PostgreSQL
===============================================================================
Script Purpose:
    Runs the ETL (Extract, Transform, Load) that fills the 'silver' schema
    from the 'bronze' schema:
        - Truncates the silver tables.
        - Inserts cleansed and standardized data from bronze.

Parameters:
    None.

Usage:
    CALL silver.load_silver();

Porting notes (T-SQL -> PostgreSQL), the cleaning rules themselves are unchanged:
    - LEN() -> LENGTH(), ISNULL() -> COALESCE(), GETDATE() -> NOW().
    - LENGTH() needs text, so the integer date columns are cast with ::TEXT
      (SQL Server converted them implicitly).
    - DATETIME - 1 (one day) -> TIMESTAMP - INTERVAL '1 day'.
    - SQL Server sorts NULLs first ascending and last descending; PostgreSQL
      does the opposite. NULLS FIRST / NULLS LAST is spelled out so that window
      functions pick the same rows as before.
    - PRINT -> RAISE NOTICE; durations use clock_timestamp() because NOW() is
      fixed for the whole transaction.
===============================================================================
*/

CREATE OR REPLACE PROCEDURE silver.load_silver()
LANGUAGE plpgsql
AS $$
DECLARE
    v_start_time        TIMESTAMP;
    v_batch_start_time  TIMESTAMP;
    v_rows              BIGINT;
    v_err_msg           TEXT;
    v_err_state         TEXT;
BEGIN
    v_batch_start_time := clock_timestamp();
    RAISE NOTICE 'Loading Silver Layer';

    -- -------------------------------------------------------------------------
    -- silver.crm_cust_info
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.crm_cust_info;
    INSERT INTO silver.crm_cust_info (
        cst_id,
        cst_key,
        cst_firstname,
        cst_lastname,
        cst_marital_status,
        cst_gndr,
        cst_create_date
    )
    SELECT
        cst_id,
        cst_key,
        TRIM(cst_firstname) AS cst_firstname,
        TRIM(cst_lastname)  AS cst_lastname,
        CASE
            WHEN UPPER(TRIM(cst_marital_status)) = 'S' THEN 'Single'
            WHEN UPPER(TRIM(cst_marital_status)) = 'M' THEN 'Married'
            ELSE 'n/a'
        END                 AS cst_marital_status, -- Normalize marital status values to readable format
        CASE
            WHEN UPPER(TRIM(cst_gndr)) = 'F' THEN 'Female'
            WHEN UPPER(TRIM(cst_gndr)) = 'M' THEN 'Male'
            ELSE 'n/a'
        END                 AS cst_gndr,           -- Normalize gender values to readable format
        cst_create_date
    FROM (
        SELECT
            *,
            ROW_NUMBER() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC NULLS LAST) AS flag_last
        FROM bronze.crm_cust_info
        WHERE cst_id IS NOT NULL
    ) t
    WHERE flag_last = 1; -- Select the most recent record per customer
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.crm_cust_info: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    -- -------------------------------------------------------------------------
    -- silver.crm_prd_info
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.crm_prd_info;
    INSERT INTO silver.crm_prd_info (
        prd_id,
        cat_id,
        prd_key,
        prd_nm,
        prd_cost,
        prd_line,
        prd_start_dt,
        prd_end_dt
    )
    SELECT
        prd_id,
        REPLACE(SUBSTRING(prd_key, 1, 5), '-', '_') AS cat_id,       -- Extract category ID
        SUBSTRING(prd_key, 7, LENGTH(prd_key))      AS prd_key,      -- Extract product key
        prd_nm,
        COALESCE(prd_cost, 0)                       AS prd_cost,
        CASE
            WHEN UPPER(TRIM(prd_line)) = 'M' THEN 'Mountain'
            WHEN UPPER(TRIM(prd_line)) = 'R' THEN 'Road'
            WHEN UPPER(TRIM(prd_line)) = 'S' THEN 'Other Sales'
            WHEN UPPER(TRIM(prd_line)) = 'T' THEN 'Touring'
            ELSE 'n/a'
        END                                         AS prd_line,     -- Map product line codes to descriptive values
        CAST(prd_start_dt AS DATE)                  AS prd_start_dt,
        CAST(
            LEAD(prd_start_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt NULLS FIRST)
                - INTERVAL '1 day'
            AS DATE
        )                                           AS prd_end_dt    -- Calculate end date as one day before the next start date
    FROM bronze.crm_prd_info;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.crm_prd_info: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    -- -------------------------------------------------------------------------
    -- silver.crm_sales_details
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.crm_sales_details;
    INSERT INTO silver.crm_sales_details (
        sls_ord_num,
        sls_prd_key,
        sls_cust_id,
        sls_order_dt,
        sls_ship_dt,
        sls_due_dt,
        sls_sales,
        sls_quantity,
        sls_price
    )
    SELECT
        sls_ord_num,
        sls_prd_key,
        sls_cust_id,
        CASE
            WHEN sls_order_dt = 0 OR LENGTH(sls_order_dt::TEXT) != 8 THEN NULL
            ELSE CAST(CAST(sls_order_dt AS VARCHAR) AS DATE)
        END AS sls_order_dt,
        CASE
            WHEN sls_ship_dt = 0 OR LENGTH(sls_ship_dt::TEXT) != 8 THEN NULL
            ELSE CAST(CAST(sls_ship_dt AS VARCHAR) AS DATE)
        END AS sls_ship_dt,
        CASE
            WHEN sls_due_dt = 0 OR LENGTH(sls_due_dt::TEXT) != 8 THEN NULL
            ELSE CAST(CAST(sls_due_dt AS VARCHAR) AS DATE)
        END AS sls_due_dt,
        CASE
            WHEN sls_sales IS NULL OR sls_sales <= 0 OR sls_sales != sls_quantity * ABS(sls_price)
                THEN sls_quantity * ABS(sls_price)
            ELSE sls_sales
        END AS sls_sales,    -- Recalculate sales if original value is missing or incorrect
        sls_quantity,
        CASE
            WHEN sls_price IS NULL OR sls_price <= 0
                THEN sls_sales / NULLIF(sls_quantity, 0)
            ELSE sls_price   -- Derive price if original value is invalid
        END AS sls_price
    FROM bronze.crm_sales_details;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.crm_sales_details: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    -- -------------------------------------------------------------------------
    -- silver.erp_cust_az12
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.erp_cust_az12;
    INSERT INTO silver.erp_cust_az12 (
        cid,
        bdate,
        gen
    )
    SELECT
        CASE
            WHEN cid LIKE 'NAS%' THEN SUBSTRING(cid, 4, LENGTH(cid)) -- Remove 'NAS' prefix if present
            ELSE cid
        END AS cid,
        CASE
            WHEN bdate > NOW() THEN NULL
            ELSE bdate
        END AS bdate, -- Set future birthdates to NULL
        CASE
            WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE') THEN 'Female'
            WHEN UPPER(TRIM(gen)) IN ('M', 'MALE') THEN 'Male'
            ELSE 'n/a'
        END AS gen    -- Normalize gender values and handle unknown cases
    FROM bronze.erp_cust_az12;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.erp_cust_az12: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    -- -------------------------------------------------------------------------
    -- silver.erp_loc_a101
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.erp_loc_a101;
    INSERT INTO silver.erp_loc_a101 (
        cid,
        cntry
    )
    SELECT
        REPLACE(cid, '-', '') AS cid,
        CASE
            WHEN TRIM(cntry) = 'DE' THEN 'Germany'
            WHEN TRIM(cntry) IN ('US', 'USA') THEN 'United States'
            WHEN TRIM(cntry) = '' OR cntry IS NULL THEN 'n/a'
            ELSE TRIM(cntry)
        END                   AS cntry -- Normalize and handle missing or blank country codes
    FROM bronze.erp_loc_a101;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.erp_loc_a101: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    -- -------------------------------------------------------------------------
    -- silver.erp_px_cat_g1v2
    -- -------------------------------------------------------------------------
    v_start_time := clock_timestamp();
    TRUNCATE TABLE silver.erp_px_cat_g1v2;
    INSERT INTO silver.erp_px_cat_g1v2 (
        id,
        cat,
        subcat,
        maintenance
    )
    SELECT
        id,
        cat,
        subcat,
        maintenance
    FROM bronze.erp_px_cat_g1v2;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    RAISE NOTICE '>> silver.erp_px_cat_g1v2: % rows in % seconds', v_rows,
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);

    RAISE NOTICE 'Loading Silver Layer is Completed - Total Load Duration: % seconds',
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_batch_start_time)::numeric, 2);
EXCEPTION
    WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err_msg = MESSAGE_TEXT, v_err_state = RETURNED_SQLSTATE;
        RAISE NOTICE 'ERROR OCCURRED DURING LOADING SILVER LAYER: % (SQLSTATE %)', v_err_msg, v_err_state;
        RAISE;  -- re-raise so the caller sees the failure (the T-SQL version swallowed it)
END;
$$;

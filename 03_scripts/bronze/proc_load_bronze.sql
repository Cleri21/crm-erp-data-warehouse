/*
===============================================================================
Stored Procedure: Load Bronze Layer (Source -> Bronze), PostgreSQL
===============================================================================
Script Purpose:
    Loads the 'bronze' schema from the source CSV files:
    - Truncates each bronze table.
    - Loads it with a server-side COPY.

Parameters:
    p_data_dir  Folder that holds source_crm/ and source_erp/, as seen by the
                PostgreSQL server. Use forward slashes on Windows.

Usage:
    CALL bronze.load_bronze();
    CALL bronze.load_bronze('F:/sql-data-warehouse-project-main/01_datasets');

Note:
    Server-side COPY reads the files as the PostgreSQL service account and
    requires superuser or the pg_read_server_files role. On Windows that often
    fails with "Permission denied". The recommended loader is the Python
    pipeline (etl/run_pipeline.py), which streams the files from the client
    with COPY ... FROM STDIN instead and needs no file permissions on the server.
===============================================================================
*/
CREATE OR REPLACE PROCEDURE bronze.load_bronze(
    p_data_dir TEXT DEFAULT 'C:/sql/dwh_project/01_datasets'
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_start_time        TIMESTAMP;
    v_batch_start_time  TIMESTAMP;
    v_table             TEXT;
    v_file              TEXT;
    v_rows              BIGINT;
    v_err_msg           TEXT;
    v_err_state         TEXT;
    -- target table => file path relative to p_data_dir
    v_sources CONSTANT TEXT[][] := ARRAY[
        ['bronze.crm_cust_info',     'source_crm/cust_info.csv'],
        ['bronze.crm_prd_info',      'source_crm/prd_info.csv'],
        ['bronze.crm_sales_details', 'source_crm/sales_details.csv'],
        ['bronze.erp_loc_a101',      'source_erp/LOC_A101.csv'],
        ['bronze.erp_cust_az12',     'source_erp/CUST_AZ12.csv'],
        ['bronze.erp_px_cat_g1v2',   'source_erp/PX_CAT_G1V2.csv']
    ];
BEGIN
    -- clock_timestamp() is the wall-clock time; NOW() is frozen at transaction start
    -- and would make every duration 0 inside a single CALL.
    v_batch_start_time := clock_timestamp();
    RAISE NOTICE 'Loading Bronze Layer';

    FOR i IN 1 .. array_length(v_sources, 1) LOOP
        v_table := v_sources[i][1];
        v_file  := rtrim(p_data_dir, '/') || '/' || v_sources[i][2];
        v_start_time := clock_timestamp();

        EXECUTE format('TRUNCATE TABLE %s', v_table);
        EXECUTE format(
            'COPY %s FROM %L WITH (FORMAT csv, HEADER true, DELIMITER %L, ENCODING %L)',
            v_table, v_file, ',', 'UTF8'
        );
        GET DIAGNOSTICS v_rows = ROW_COUNT;

        RAISE NOTICE '>> %: % rows in % seconds',
            v_table, v_rows,
            round(EXTRACT(EPOCH FROM clock_timestamp() - v_start_time)::numeric, 2);
    END LOOP;

    RAISE NOTICE 'Loading Bronze Layer is Completed - Total Load Duration: % seconds',
        round(EXTRACT(EPOCH FROM clock_timestamp() - v_batch_start_time)::numeric, 2);
EXCEPTION
    WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_err_msg = MESSAGE_TEXT, v_err_state = RETURNED_SQLSTATE;
        RAISE NOTICE 'ERROR OCCURRED DURING LOADING BRONZE LAYER: % (SQLSTATE %)', v_err_msg, v_err_state;
        RAISE;  -- re-raise so the caller sees the failure (the T-SQL version swallowed it)
END;
$$;

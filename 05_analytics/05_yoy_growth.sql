/*
===============================================================================
Year-over-Year Growth
===============================================================================
Yearly revenue compared with the previous year, overall and per category.
Note: the first and last years in the data are partial years, so their
growth numbers compare different lengths of time.
===============================================================================
*/

-- Overall
WITH yearly AS (
    SELECT
        EXTRACT(YEAR FROM order_date)::int AS order_year,
        SUM(sales_amount)                  AS revenue,
        COUNT(DISTINCT order_number)       AS orders,
        COUNT(DISTINCT DATE_TRUNC('month', order_date)) AS months_with_sales
    FROM gold.fact_sales
    WHERE order_date IS NOT NULL
    GROUP BY EXTRACT(YEAR FROM order_date)
)
SELECT
    order_year,
    months_with_sales,
    revenue,
    LAG(revenue) OVER (ORDER BY order_year)        AS prev_year_revenue,
    revenue - LAG(revenue) OVER (ORDER BY order_year) AS revenue_change,
    ROUND(100.0 * (revenue - LAG(revenue) OVER (ORDER BY order_year))
          / NULLIF(LAG(revenue) OVER (ORDER BY order_year), 0), 2) AS yoy_growth_pct,
    orders
FROM yearly
ORDER BY order_year;

-- Per category
WITH yearly_category AS (
    SELECT
        p.category,
        EXTRACT(YEAR FROM f.order_date)::int AS order_year,
        SUM(f.sales_amount)                  AS revenue
    FROM gold.fact_sales f
    JOIN gold.dim_products p
        ON p.product_key = f.product_key
    WHERE f.order_date IS NOT NULL
    GROUP BY p.category, EXTRACT(YEAR FROM f.order_date)
)
SELECT
    category,
    order_year,
    revenue,
    LAG(revenue) OVER (PARTITION BY category ORDER BY order_year) AS prev_year_revenue,
    ROUND(100.0 * (revenue - LAG(revenue) OVER (PARTITION BY category ORDER BY order_year))
          / NULLIF(LAG(revenue) OVER (PARTITION BY category ORDER BY order_year), 0), 2) AS yoy_growth_pct
FROM yearly_category
ORDER BY category, order_year;

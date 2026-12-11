/*
===============================================================================
Monthly Sales Trend
===============================================================================
Revenue, customers and units per month, with a running total and a 3-month
moving average to smooth out the noise.
===============================================================================
*/

WITH monthly AS (
    SELECT
        DATE_TRUNC('month', f.order_date)::date AS order_month,
        SUM(f.sales_amount)                     AS revenue,
        COUNT(DISTINCT f.customer_key)          AS customers,
        SUM(f.quantity)                         AS units_sold
    FROM gold.fact_sales f
    WHERE f.order_date IS NOT NULL   -- 19 orders have an unusable date in the source
    GROUP BY DATE_TRUNC('month', f.order_date)
)
SELECT
    TO_CHAR(order_month, 'YYYY-MM')                     AS month,
    revenue,
    customers,
    units_sold,
    SUM(revenue) OVER (ORDER BY order_month)            AS running_revenue,
    ROUND(AVG(revenue) OVER (
        ORDER BY order_month
        ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
    ), 0)                                               AS moving_avg_3m
FROM monthly
ORDER BY order_month;

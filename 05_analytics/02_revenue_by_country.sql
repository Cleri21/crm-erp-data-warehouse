/*
===============================================================================
Revenue by Country
===============================================================================
Where do revenue and customers come from, and how much does an average order
bring in each country?
===============================================================================
*/

SELECT
    c.country,
    COUNT(DISTINCT c.customer_key)                          AS customers,
    COUNT(DISTINCT f.order_number)                          AS orders,
    SUM(f.sales_amount)                                     AS total_revenue,
    ROUND(SUM(f.sales_amount)::numeric
          / NULLIF(COUNT(DISTINCT f.order_number), 0), 2)   AS avg_order_value,
    ROUND(100.0 * SUM(f.sales_amount)
          / SUM(SUM(f.sales_amount)) OVER (), 2)            AS pct_of_total_revenue
FROM gold.fact_sales f
JOIN gold.dim_customers c
    ON c.customer_key = f.customer_key
GROUP BY c.country
ORDER BY total_revenue DESC;

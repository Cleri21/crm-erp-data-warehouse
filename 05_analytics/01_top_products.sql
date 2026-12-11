/*
===============================================================================
Top Products
===============================================================================
Which products bring in the most revenue, and how do they rank inside their
own category?
===============================================================================
*/

-- Top 10 products by revenue
SELECT
    RANK() OVER (ORDER BY SUM(f.sales_amount) DESC)  AS revenue_rank,
    p.product_name,
    p.category,
    p.subcategory,
    SUM(f.sales_amount)                              AS total_revenue,
    SUM(f.quantity)                                  AS units_sold,
    COUNT(DISTINCT f.order_number)                   AS orders,
    ROUND(100.0 * SUM(f.sales_amount)
          / SUM(SUM(f.sales_amount)) OVER (), 2)     AS pct_of_total_revenue
FROM gold.fact_sales f
JOIN gold.dim_products p
    ON p.product_key = f.product_key
GROUP BY p.product_name, p.category, p.subcategory
ORDER BY total_revenue DESC
LIMIT 10;

-- Best 3 products inside each category
WITH product_revenue AS (
    SELECT
        p.category,
        p.product_name,
        SUM(f.sales_amount) AS total_revenue,
        RANK() OVER (PARTITION BY p.category ORDER BY SUM(f.sales_amount) DESC) AS rank_in_category
    FROM gold.fact_sales f
    JOIN gold.dim_products p
        ON p.product_key = f.product_key
    GROUP BY p.category, p.product_name
)
SELECT category, rank_in_category, product_name, total_revenue
FROM product_revenue
WHERE rank_in_category <= 3
ORDER BY category, rank_in_category;

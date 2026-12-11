/*
===============================================================================
Customer Segments
===============================================================================
Groups customers by how long they have been buying and how much they spent:
    VIP     : at least 12 months of history and more than 5,000 spent
    Regular : at least 12 months of history and 5,000 or less spent
    New     : less than 12 months of history
===============================================================================
*/

WITH customer_spend AS (
    SELECT
        c.customer_key,
        c.country,
        c.gender,
        DATE_PART('year', AGE(MAX(f.order_date), MIN(f.order_date))) * 12
          + DATE_PART('month', AGE(MAX(f.order_date), MIN(f.order_date))) AS lifespan_months,
        SUM(f.sales_amount)               AS total_spent,
        COUNT(DISTINCT f.order_number)    AS orders
    FROM gold.fact_sales f
    JOIN gold.dim_customers c
        ON c.customer_key = f.customer_key
    WHERE f.order_date IS NOT NULL
    GROUP BY c.customer_key, c.country, c.gender
),
segmented AS (
    SELECT
        *,
        CASE
            WHEN lifespan_months >= 12 AND total_spent > 5000 THEN 'VIP'
            WHEN lifespan_months >= 12                        THEN 'Regular'
            ELSE 'New'
        END AS segment
    FROM customer_spend
)
SELECT
    segment,
    COUNT(*)                                        AS customers,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_customers,
    SUM(total_spent)                                AS revenue,
    ROUND(100.0 * SUM(total_spent)
          / SUM(SUM(total_spent)) OVER (), 2)       AS pct_of_revenue,
    ROUND(AVG(total_spent), 2)                      AS avg_spent_per_customer,
    ROUND(AVG(orders), 2)                           AS avg_orders_per_customer
FROM segmented
GROUP BY segment
ORDER BY revenue DESC;

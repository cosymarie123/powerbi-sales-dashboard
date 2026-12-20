-- Checks and reconciliation for payments. Run it after the warehouse has been loaded.

USE OlistDW;
GO

-- A. Quality checks on the raw payments (a count of 0 means the check is clean)
SELECT check_name, issue_count
FROM (
    SELECT 'payments: duplicate (order_id, payment_sequential)' AS check_name,
           COUNT(*) - (SELECT COUNT(*) FROM (SELECT DISTINCT order_id, payment_sequential
                                             FROM stg.order_payments) d) AS issue_count
    FROM stg.order_payments
    UNION ALL SELECT 'payments: order_id not in orders', COUNT(*)
           FROM stg.order_payments p
           WHERE NOT EXISTS (SELECT 1 FROM stg.orders o WHERE o.order_id = p.order_id)
    UNION ALL SELECT 'payments: payment_value null or negative', COUNT(*)
           FROM stg.order_payments
           WHERE TRY_CAST(REPLACE(payment_value, CHAR(13), '') AS DECIMAL(12,2)) IS NULL
              OR TRY_CAST(REPLACE(payment_value, CHAR(13), '') AS DECIMAL(12,2)) < 0
    UNION ALL SELECT 'payments: payment_value = 0', COUNT(*)
           FROM stg.order_payments
           WHERE TRY_CAST(REPLACE(payment_value, CHAR(13), '') AS DECIMAL(12,2)) = 0
    UNION ALL SELECT 'payments: installments null or < 1', COUNT(*)
           FROM stg.order_payments
           WHERE TRY_CAST(payment_installments AS INT) IS NULL
              OR TRY_CAST(payment_installments AS INT) < 1
    UNION ALL SELECT 'payments: type missing or not_defined', COUNT(*)
           FROM stg.order_payments
           WHERE NULLIF(LTRIM(RTRIM(payment_type)), '') IS NULL
              OR LTRIM(RTRIM(payment_type)) = 'not_defined'
    UNION ALL SELECT 'orders: no payment rows', COUNT(*)
           FROM stg.orders o
           WHERE NOT EXISTS (SELECT 1 FROM stg.order_payments p WHERE p.order_id = o.order_id)
) x
ORDER BY issue_count DESC;

-- B. Did everything in staging reach FactPayments? (rows and money must match)
SELECT (SELECT COUNT(*) FROM stg.order_payments) AS stg_rows,
       (SELECT COUNT(*) FROM dwh.FactPayments)   AS fact_rows,
       (SELECT SUM(TRY_CAST(REPLACE(payment_value, CHAR(13), '') AS DECIMAL(12,2)))
        FROM stg.order_payments)                 AS stg_value,
       (SELECT SUM(payment_value) FROM dwh.FactPayments) AS fact_value;

-- C. Sales versus payments, order by order (price + freight against what the customer paid)
SELECT order_id, SUM(price + freight_value) AS sales_total
INTO #s FROM dwh.FactSales GROUP BY order_id;

SELECT order_id, SUM(payment_value) AS paid_total
INTO #p FROM dwh.FactPayments GROUP BY order_id;

SELECT COUNT(*)                                                          AS orders_compared,
       SUM(CASE WHEN ABS(s.sales_total - p.paid_total) <= 0.01 THEN 1 ELSE 0 END) AS orders_matching,
       SUM(CASE WHEN p.paid_total - s.sales_total > 0.01 THEN 1 ELSE 0 END)       AS paid_more,
       SUM(CASE WHEN s.sales_total - p.paid_total > 0.01 THEN 1 ELSE 0 END)       AS paid_less,
       SUM(s.sales_total)                                                AS sales_plus_freight,
       SUM(p.paid_total)                                                 AS total_paid
FROM #s s
JOIN #p p ON p.order_id = s.order_id;

-- D. Orders that exist on one side only
SELECT (SELECT COUNT(DISTINCT order_id) FROM dwh.FactSales
        WHERE order_id NOT IN (SELECT order_id FROM dwh.FactPayments)) AS orders_with_items_but_no_payment,
       (SELECT COUNT(DISTINCT order_id) FROM dwh.FactPayments
        WHERE order_id NOT IN (SELECT order_id FROM dwh.FactSales))    AS orders_with_payment_but_no_items;

-- E. The 10 biggest differences, to look at by hand
SELECT TOP (10) s.order_id, s.sales_total, p.paid_total,
       p.paid_total - s.sales_total AS difference,
       (SELECT MAX(f.payment_installments) FROM dwh.FactPayments f WHERE f.order_id = s.order_id) AS max_installments,
       (SELECT COUNT(*) FROM dwh.FactPayments f WHERE f.order_id = s.order_id) AS payment_rows
FROM #s s
JOIN #p p ON p.order_id = s.order_id
WHERE ABS(p.paid_total - s.sales_total) > 0.01
ORDER BY ABS(p.paid_total - s.sales_total) DESC;

DROP TABLE #s;
DROP TABLE #p;
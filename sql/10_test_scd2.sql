-- Test for SCD Type 2 on DimCustomer. Run it after 09_scd2_dimcustomer.sql.
-- It picks a customer with orders on at least two different days, changes the state of their
-- latest order in staging, loads, and shows how the history is kept.
-- At the end it puts staging back and rebuilds the warehouse, so the dashboard numbers stay the same.

USE OlistDW;
GO

-- Start from a clean full load
EXEC dwh.usp_Load_All;
GO

DECLARE @uid NVARCHAR(50), @latest_cid NVARCHAR(50), @latest_date DATE, @old_raw NVARCHAR(10);

-- A customer whose latest order has items, and who has an earlier order with items on an earlier day.
-- (Some orders in Olist have no item rows, e.g. cancelled ones, and those never reach FactSales.)
;WITH ord AS (
    SELECT c.customer_unique_id,
           o.order_id,
           TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS ts,
           CASE WHEN EXISTS (SELECT 1 FROM stg.order_items i WHERE i.order_id = o.order_id)
                THEN 1 ELSE 0 END AS has_items
    FROM stg.customers c
    JOIN stg.orders o ON o.customer_id = c.customer_id
), r AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY customer_unique_id ORDER BY ts DESC, order_id DESC) AS rn
    FROM ord
)
SELECT TOP (1) @uid = a.customer_unique_id
FROM r a
WHERE a.rn = 1 AND a.has_items = 1
  AND EXISTS (SELECT 1 FROM r b
              WHERE b.customer_unique_id = a.customer_unique_id
                AND b.rn > 1 AND b.has_items = 1
                AND CAST(b.ts AS DATE) < CAST(a.ts AS DATE))
ORDER BY a.customer_unique_id;

-- Their latest order (the one the dimension reads city and state from)
SELECT TOP (1) @latest_cid  = c.customer_id,
               @latest_date = CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE),
               @old_raw     = c.customer_state
FROM stg.customers c
JOIN stg.orders o ON o.customer_id = c.customer_id
WHERE c.customer_unique_id = @uid
ORDER BY TRY_CAST(o.order_purchase_timestamp AS DATETIME2) DESC, o.order_id DESC;

-- The customer "moves" to state ZZ from the day of their latest order
UPDATE stg.customers SET customer_state = N'ZZ' WHERE customer_id = @latest_cid;
EXEC dwh.usp_Load_Incremental @effective_date = @latest_date;

-- Result 1: two versions of the same customer
SELECT customer_key, customer_unique_id, city, state, valid_from, valid_to, is_current
FROM dwh.DimCustomer
WHERE customer_unique_id = @uid
ORDER BY valid_from;

-- Result 2: each order of this customer points to the version that was valid on its purchase date
SELECT f.order_id, d.full_date AS purchase_date, c.state AS state_in_dimension, c.is_current
FROM dwh.FactSales f
JOIN dwh.DimDate d     ON d.date_key = f.purchase_date_key
JOIN dwh.DimCustomer c ON c.customer_key = f.customer_key
WHERE c.customer_unique_id = @uid
ORDER BY d.full_date;

-- Result 3: what this load did (DimCustomer: 1 inserted, 1 updated; FactSales: orders on the new version were relinked)
SELECT TOP (5) log_id, step_name, rows_inserted, rows_updated, status
FROM dwh.EtlLog ORDER BY log_id DESC;

-- Load again with the same data: nothing should change
EXEC dwh.usp_Load_Incremental @effective_date = @latest_date;
-- Result 4: all zeros
SELECT TOP (5) log_id, step_name, rows_inserted, rows_updated, status
FROM dwh.EtlLog ORDER BY log_id DESC;

-- Put staging back and rebuild, so everything is as before the test
UPDATE stg.customers SET customer_state = @old_raw WHERE customer_id = @latest_cid;
EXEC dwh.usp_Load_All;
GO

-- Result 5: back to normal. Expected: 112650 rows, 13591643.70, 96096 customer rows
SELECT (SELECT COUNT(*) FROM dwh.FactSales)    AS fact_rows,
       (SELECT SUM(price) FROM dwh.FactSales)  AS fact_price,
       (SELECT COUNT(*) FROM dwh.DimCustomer)  AS dim_customer_rows;
-- Test for the incremental load. Run it after 07_incremental_load.sql.
-- It empties the warehouse, then loads it in several rounds like new data arriving over time.
-- Look at the EtlLog result at the end to see what each round inserted and updated.

USE OlistDW;
GO

-- Start from an empty warehouse
IF OBJECT_ID('dwh.FactPayments') IS NOT NULL DELETE FROM dwh.FactPayments;
IF OBJECT_ID('dwh.DimPaymentType') IS NOT NULL DELETE FROM dwh.DimPaymentType;
DELETE FROM dwh.FactSales;
DELETE FROM dwh.DimDate;
DELETE FROM dwh.DimProduct;
DELETE FROM dwh.DimCustomer;
DELETE FROM dwh.DimSeller;
DBCC CHECKIDENT ('dwh.DimProduct',  RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dwh.DimCustomer', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dwh.DimSeller',   RESEED, 0) WITH NO_INFOMSGS;
DELETE FROM dwh.EtlLog;
GO

-- Round 1: orders up to the end of 2017 have arrived
EXEC dwh.usp_Load_Incremental @cutoff = '2017-12-31';
-- Round 2: orders up to June 2018
EXEC dwh.usp_Load_Incremental @cutoff = '2018-06-30';
-- Round 3: everything
EXEC dwh.usp_Load_Incremental;
-- Round 4: nothing new, so every step should show 0 inserted and 0 updated
EXEC dwh.usp_Load_Incremental;
GO

-- Round 5 and 6: change one price in staging, load, then change it back
DECLARE @oid NVARCHAR(50), @oiid NVARCHAR(10), @old NVARCHAR(30);
SELECT TOP (1) @oid = order_id, @oiid = order_item_id, @old = price
FROM stg.order_items ORDER BY order_id, order_item_id;

UPDATE stg.order_items SET price = '9999.00' WHERE order_id = @oid AND order_item_id = @oiid;
EXEC dwh.usp_Load_Incremental;        -- FactSales should show 1 updated

UPDATE stg.order_items SET price = @old WHERE order_id = @oid AND order_item_id = @oiid;
EXEC dwh.usp_Load_Incremental;        -- FactSales should show 1 updated again
GO

-- What happened in each round (log_id order = round order)
SELECT log_id, step_name, rows_inserted, rows_updated, status
FROM dwh.EtlLog
ORDER BY log_id;

-- Final check: must match the full load
SELECT COUNT(*) AS fact_rows, SUM(price) AS fact_price FROM dwh.FactSales;
-- Expected: 112650 rows and 13591643.70
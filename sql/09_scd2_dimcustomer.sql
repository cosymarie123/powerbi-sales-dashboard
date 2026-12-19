-- SCD Type 2 for DimCustomer.
-- Before: when a customer's city or state changed, the row was overwritten and the old value was lost.
-- After:  the old row is closed (valid_to is set, is_current = 0) and a new row is added,
--         so every order points to the customer's details as they were on the purchase date.
-- Run 07_incremental_load.sql first. This file is safe to run more than once.

USE OlistDW;
GO

-- 1. Version columns
IF COL_LENGTH('dwh.DimCustomer', 'valid_from') IS NULL
    ALTER TABLE dwh.DimCustomer ADD valid_from DATE NOT NULL
        CONSTRAINT DF_DimCustomer_valid_from DEFAULT ('1900-01-01');
IF COL_LENGTH('dwh.DimCustomer', 'valid_to') IS NULL
    ALTER TABLE dwh.DimCustomer ADD valid_to DATE NOT NULL
        CONSTRAINT DF_DimCustomer_valid_to DEFAULT ('9999-12-31');
IF COL_LENGTH('dwh.DimCustomer', 'is_current') IS NULL
    ALTER TABLE dwh.DimCustomer ADD is_current BIT NOT NULL
        CONSTRAINT DF_DimCustomer_is_current DEFAULT (1);
GO

-- 2. A customer can now have several rows, so the old UNIQUE rule on customer_unique_id must go
DECLARE @c SYSNAME, @sql NVARCHAR(400);
SELECT @c = kc.name
FROM sys.key_constraints kc
JOIN sys.index_columns ic ON ic.object_id = kc.parent_object_id AND ic.index_id = kc.unique_index_id
JOIN sys.columns col      ON col.object_id = ic.object_id AND col.column_id = ic.column_id
WHERE kc.parent_object_id = OBJECT_ID('dwh.DimCustomer')
  AND kc.type = 'UQ'
  AND col.name = 'customer_unique_id';
IF @c IS NOT NULL
BEGIN
    SET @sql = N'ALTER TABLE dwh.DimCustomer DROP CONSTRAINT ' + QUOTENAME(@c);
    EXEC (@sql);
END
GO

-- 3. The same customer cannot have two versions that start on the same day
IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE name = 'UX_DimCustomer_version' AND object_id = OBJECT_ID('dwh.DimCustomer'))
    CREATE UNIQUE INDEX UX_DimCustomer_version ON dwh.DimCustomer (customer_unique_id, valid_from);
GO

-- 4. DimCustomer load with SCD type 2
--    @effective_date = the day the new city/state starts to count (default: today)
CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimCustomer
    @run_id         UNIQUEIDENTIFIER,
    @effective_date DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT = 0, @upd INT = 0;
    IF @effective_date IS NULL SET @effective_date = CAST(GETDATE() AS DATE);

    -- What the source says today: one row per real customer, from their latest order
    SELECT customer_unique_id, customer_city AS city, customer_state AS state
    INTO #src
    FROM (
        SELECT c.customer_unique_id,
               c.customer_city,
               REPLACE(c.customer_state, CHAR(13), '') AS customer_state,
               ROW_NUMBER() OVER (
                   PARTITION BY c.customer_unique_id
                   ORDER BY TRY_CAST(NULLIF(o.order_purchase_timestamp,'') AS DATETIME2) DESC,
                            o.order_id DESC) AS rn
        FROM stg.customers c
        LEFT JOIN stg.orders o ON o.customer_id = c.customer_id
    ) x
    WHERE rn = 1;

    -- Step 1: close the current row of every customer whose city or state changed
    UPDATE t
    SET t.valid_to   = DATEADD(DAY, -1, @effective_date),
        t.is_current = 0
    FROM dwh.DimCustomer t
    JOIN #src s ON s.customer_unique_id = t.customer_unique_id
    WHERE t.is_current = 1
      AND (ISNULL(t.city, '')  <> ISNULL(s.city, '')
           OR ISNULL(t.state, '') <> ISNULL(s.state, ''));
    SET @upd = @@ROWCOUNT;

    -- Step 2: add a current row for customers that have none (changed ones and brand-new ones)
    INSERT INTO dwh.DimCustomer (customer_unique_id, city, state, valid_from, valid_to, is_current)
    SELECT s.customer_unique_id, s.city, s.state,
           CASE WHEN EXISTS (SELECT 1 FROM dwh.DimCustomer x
                             WHERE x.customer_unique_id = s.customer_unique_id)
                THEN @effective_date            -- an older version exists, so this is a change
                ELSE CAST('1900-01-01' AS DATE) -- first time we see this customer
           END,
           '9999-12-31', 1
    FROM #src s
    WHERE NOT EXISTS (SELECT 1 FROM dwh.DimCustomer t
                      WHERE t.customer_unique_id = s.customer_unique_id AND t.is_current = 1);
    SET @ins = @@ROWCOUNT;

    EXEC dwh.usp_LogStep @run_id, N'DimCustomer', @ins, @upd, @start;
END;
GO

-- 5. FactSales: link each item to the customer version that was valid on the purchase date
CREATE OR ALTER PROCEDURE dwh.usp_Merge_FactSales @run_id UNIQUEIDENTIFIER, @cutoff DATE = NULL AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT, @upd INT;
    DECLARE @changes TABLE (act NVARCHAR(10));

    MERGE dwh.FactSales AS t
    USING (
        SELECT i.order_id,
               TRY_CAST(i.order_item_id AS INT) AS order_item_id,
               dp.product_key, dc.customer_key, ds.seller_key,
               CONVERT(INT, CONVERT(CHAR(8), CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE), 112)) AS purchase_date_key,
               o.order_status,
               TRY_CAST(i.price AS DECIMAL(12,2)) AS price,
               TRY_CAST(REPLACE(i.freight_value, CHAR(13), '') AS DECIMAL(12,2)) AS freight_value
        FROM stg.order_items i
        JOIN stg.orders      o  ON o.order_id = i.order_id
        JOIN stg.customers   c  ON c.customer_id = o.customer_id
        JOIN dwh.DimProduct  dp ON dp.product_id = i.product_id
        JOIN dwh.DimCustomer dc ON dc.customer_unique_id = c.customer_unique_id
                               AND CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE)
                                   BETWEEN dc.valid_from AND dc.valid_to
        JOIN dwh.DimSeller   ds ON ds.seller_id = i.seller_id
        WHERE @cutoff IS NULL
           OR CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE) <= @cutoff
    ) AS s
       ON t.order_id = s.order_id AND t.order_item_id = s.order_item_id
    WHEN MATCHED AND (t.product_key <> s.product_key
                      OR t.customer_key <> s.customer_key
                      OR t.seller_key <> s.seller_key
                      OR t.purchase_date_key <> s.purchase_date_key
                      OR ISNULL(t.order_status, '') <> ISNULL(s.order_status, '')
                      OR t.price <> s.price
                      OR t.freight_value <> s.freight_value)
        THEN UPDATE SET t.product_key = s.product_key,
                        t.customer_key = s.customer_key,
                        t.seller_key = s.seller_key,
                        t.purchase_date_key = s.purchase_date_key,
                        t.order_status = s.order_status,
                        t.price = s.price,
                        t.freight_value = s.freight_value
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (order_id, order_item_id, product_key, customer_key, seller_key,
                     purchase_date_key, order_status, price, freight_value)
             VALUES (s.order_id, s.order_item_id, s.product_key, s.customer_key, s.seller_key,
                     s.purchase_date_key, s.order_status, s.price, s.freight_value)
    OUTPUT $action INTO @changes;

    SELECT @ins = COUNT(CASE WHEN act = 'INSERT' THEN 1 END),
           @upd = COUNT(CASE WHEN act = 'UPDATE' THEN 1 END) FROM @changes;
    EXEC dwh.usp_LogStep @run_id, N'FactSales', @ins, @upd, @start;
END;
GO

-- 6. The main procedure now also takes @effective_date
CREATE OR ALTER PROCEDURE dwh.usp_Load_Incremental
    @cutoff         DATE = NULL,
    @effective_date DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @run_id UNIQUEIDENTIFIER = NEWID();

    BEGIN TRY
        BEGIN TRAN;
        EXEC dwh.usp_Merge_DimDate     @run_id;
        EXEC dwh.usp_Merge_DimProduct  @run_id;
        EXEC dwh.usp_Merge_DimCustomer @run_id, @effective_date;
        EXEC dwh.usp_Merge_DimSeller   @run_id;
        EXEC dwh.usp_Merge_FactSales   @run_id, @cutoff;
        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        INSERT INTO dwh.EtlLog (run_id, step_name, started_at, finished_at, status, error_message)
        VALUES (@run_id, N'usp_Load_Incremental', SYSDATETIME(), SYSDATETIME(), 'FAILED', ERROR_MESSAGE());
        THROW;
    END CATCH;
END;
GO
-- Incremental load for the Olist warehouse.
-- Instead of deleting everything and reloading (dwh.usp_Load_All), each table is synced
-- with MERGE: new rows are inserted, changed rows are updated, unchanged rows are left alone.
-- Every step writes how many rows it inserted and updated into dwh.EtlLog.

USE OlistDW;
GO

IF OBJECT_ID('dwh.EtlLog') IS NULL
CREATE TABLE dwh.EtlLog (
    log_id        INT IDENTITY(1,1) PRIMARY KEY,
    run_id        UNIQUEIDENTIFIER NOT NULL,
    step_name     NVARCHAR(100)    NOT NULL,
    rows_inserted INT              NOT NULL DEFAULT 0,
    rows_updated  INT              NOT NULL DEFAULT 0,
    started_at    DATETIME2        NOT NULL,
    finished_at   DATETIME2        NULL,
    status        NVARCHAR(20)     NOT NULL,
    error_message NVARCHAR(4000)   NULL
);
GO

CREATE OR ALTER PROCEDURE dwh.usp_LogStep
    @run_id        UNIQUEIDENTIFIER,
    @step_name     NVARCHAR(100),
    @rows_inserted INT,
    @rows_updated  INT,
    @started_at    DATETIME2
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dwh.EtlLog (run_id, step_name, rows_inserted, rows_updated, started_at, finished_at, status)
    VALUES (@run_id, @step_name, @rows_inserted, @rows_updated, @started_at, SYSDATETIME(), 'OK');
END;
GO

-- DimDate: only add days that are not there yet
CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimDate @run_id UNIQUEIDENTIFIER AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @from DATE, @to DATE, @ins INT;

    SELECT @from = MIN(CAST(TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2) AS DATE)),
           @to   = MAX(CAST(TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2) AS DATE))
    FROM stg.orders;

    SET @from = DATEFROMPARTS(YEAR(@from), 1, 1);
    SET @to   = DATEFROMPARTS(YEAR(@to), 12, 31);

    ;WITH d AS (
        SELECT @from AS dt
        UNION ALL
        SELECT DATEADD(DAY, 1, dt) FROM d WHERE dt < @to
    )
    INSERT INTO dwh.DimDate (date_key, full_date, [year], [quarter], [month], month_name, day_of_week)
    SELECT CONVERT(INT, CONVERT(CHAR(8), dt, 112)), dt, YEAR(dt), DATEPART(QUARTER, dt),
           MONTH(dt), DATENAME(MONTH, dt), DATENAME(WEEKDAY, dt)
    FROM d
    WHERE NOT EXISTS (SELECT 1 FROM dwh.DimDate x
                      WHERE x.date_key = CONVERT(INT, CONVERT(CHAR(8), d.dt, 112)))
    OPTION (MAXRECURSION 0);

    SET @ins = @@ROWCOUNT;
    EXEC dwh.usp_LogStep @run_id, N'DimDate', @ins, 0, @start;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimProduct @run_id UNIQUEIDENTIFIER AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT, @upd INT;
    DECLARE @changes TABLE (act NVARCHAR(10));

    MERGE dwh.DimProduct AS t
    USING (
        SELECT p.product_id,
               COALESCE(REPLACE(tr.product_category_name_english, CHAR(13), ''),
                        NULLIF(p.product_category_name, ''),
                        'unknown') AS category_name_english,
               TRY_CAST(NULLIF(REPLACE(p.product_weight_g, CHAR(13), ''), '') AS DECIMAL(10,2)) AS weight_g
        FROM stg.products p
        LEFT JOIN stg.category_translation tr
               ON tr.product_category_name = p.product_category_name
    ) AS s
       ON t.product_id = s.product_id
    WHEN MATCHED AND (t.category_name_english <> s.category_name_english
                      OR ISNULL(t.weight_g, -1) <> ISNULL(s.weight_g, -1))
        THEN UPDATE SET t.category_name_english = s.category_name_english,
                        t.weight_g              = s.weight_g
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (product_id, category_name_english, weight_g)
             VALUES (s.product_id, s.category_name_english, s.weight_g)
    OUTPUT $action INTO @changes;

    SELECT @ins = COUNT(CASE WHEN act = 'INSERT' THEN 1 END),
           @upd = COUNT(CASE WHEN act = 'UPDATE' THEN 1 END) FROM @changes;
    EXEC dwh.usp_LogStep @run_id, N'DimProduct', @ins, @upd, @start;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimCustomer @run_id UNIQUEIDENTIFIER AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT, @upd INT;
    DECLARE @changes TABLE (act NVARCHAR(10));

    MERGE dwh.DimCustomer AS t
    USING (
        SELECT customer_unique_id, customer_city AS city, customer_state AS state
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
        WHERE rn = 1
    ) AS s
       ON t.customer_unique_id = s.customer_unique_id
    WHEN MATCHED AND (ISNULL(t.city, '')  <> ISNULL(s.city, '')
                      OR ISNULL(t.state, '') <> ISNULL(s.state, ''))
        THEN UPDATE SET t.city = s.city, t.state = s.state
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (customer_unique_id, city, state)
             VALUES (s.customer_unique_id, s.city, s.state)
    OUTPUT $action INTO @changes;

    SELECT @ins = COUNT(CASE WHEN act = 'INSERT' THEN 1 END),
           @upd = COUNT(CASE WHEN act = 'UPDATE' THEN 1 END) FROM @changes;
    EXEC dwh.usp_LogStep @run_id, N'DimCustomer', @ins, @upd, @start;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimSeller @run_id UNIQUEIDENTIFIER AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT, @upd INT;
    DECLARE @changes TABLE (act NVARCHAR(10));

    MERGE dwh.DimSeller AS t
    USING (
        SELECT seller_id, seller_city AS city, REPLACE(seller_state, CHAR(13), '') AS state
        FROM stg.sellers
    ) AS s
       ON t.seller_id = s.seller_id
    WHEN MATCHED AND (ISNULL(t.city, '')  <> ISNULL(s.city, '')
                      OR ISNULL(t.state, '') <> ISNULL(s.state, ''))
        THEN UPDATE SET t.city = s.city, t.state = s.state
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (seller_id, city, state) VALUES (s.seller_id, s.city, s.state)
    OUTPUT $action INTO @changes;

    SELECT @ins = COUNT(CASE WHEN act = 'INSERT' THEN 1 END),
           @upd = COUNT(CASE WHEN act = 'UPDATE' THEN 1 END) FROM @changes;
    EXEC dwh.usp_LogStep @run_id, N'DimSeller', @ins, @upd, @start;
END;
GO

-- FactSales: @cutoff lets you pretend that only orders up to that date have arrived so far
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

-- Runs all steps in one transaction. If anything fails, nothing is changed and the error is logged.
CREATE OR ALTER PROCEDURE dwh.usp_Load_Incremental @cutoff DATE = NULL AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @run_id UNIQUEIDENTIFIER = NEWID();

    BEGIN TRY
        BEGIN TRAN;
        EXEC dwh.usp_Merge_DimDate     @run_id;
        EXEC dwh.usp_Merge_DimProduct  @run_id;
        EXEC dwh.usp_Merge_DimCustomer @run_id;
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
-- Payments: a second fact table next to FactSales.
-- One payment of an order is one row. An order can have several payments (card plus voucher,
-- or several installments plans), so payments must NOT be joined into FactSales, or the revenue
-- would be counted more than once. FactPayments shares DimDate and DimCustomer with FactSales.
-- Run it after 07 and 09 (it needs the SCD type 2 columns of DimCustomer and dwh.usp_LogStep).

USE OlistDW;
GO

IF OBJECT_ID('dwh.DimPaymentType') IS NULL
CREATE TABLE dwh.DimPaymentType (
    payment_type_key INT IDENTITY(1,1) PRIMARY KEY,
    payment_type     NVARCHAR(30) NOT NULL UNIQUE
);
GO

IF OBJECT_ID('dwh.FactPayments') IS NULL
CREATE TABLE dwh.FactPayments (
    order_id             NVARCHAR(50)  NOT NULL,
    payment_sequential   INT           NOT NULL,
    payment_type_key     INT           NOT NULL REFERENCES dwh.DimPaymentType(payment_type_key),
    customer_key         INT           NOT NULL REFERENCES dwh.DimCustomer(customer_key),
    purchase_date_key    INT           NOT NULL REFERENCES dwh.DimDate(date_key),
    payment_installments INT           NOT NULL,
    payment_value        DECIMAL(12,2) NOT NULL,
    PRIMARY KEY (order_id, payment_sequential)
);
GO

CREATE OR ALTER PROCEDURE dwh.usp_Merge_DimPaymentType @run_id UNIQUEIDENTIFIER AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT;

    INSERT INTO dwh.DimPaymentType (payment_type)
    SELECT DISTINCT LTRIM(RTRIM(p.payment_type))
    FROM stg.order_payments p
    WHERE NULLIF(LTRIM(RTRIM(p.payment_type)), '') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM dwh.DimPaymentType d
                      WHERE d.payment_type = LTRIM(RTRIM(p.payment_type)));
    SET @ins = @@ROWCOUNT;

    EXEC dwh.usp_LogStep @run_id, N'DimPaymentType', @ins, 0, @start;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Merge_FactPayments @run_id UNIQUEIDENTIFIER, @cutoff DATE = NULL AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME(), @ins INT, @upd INT;
    DECLARE @changes TABLE (act NVARCHAR(10));

    MERGE dwh.FactPayments AS t
    USING (
        SELECT p.order_id,
               TRY_CAST(p.payment_sequential AS INT) AS payment_sequential,
               pt.payment_type_key,
               dc.customer_key,
               CONVERT(INT, CONVERT(CHAR(8), CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE), 112)) AS purchase_date_key,
               TRY_CAST(p.payment_installments AS INT) AS payment_installments,
               TRY_CAST(REPLACE(p.payment_value, CHAR(13), '') AS DECIMAL(12,2)) AS payment_value
        FROM stg.order_payments p
        JOIN stg.orders         o  ON o.order_id = p.order_id
        JOIN stg.customers      c  ON c.customer_id = o.customer_id
        JOIN dwh.DimPaymentType pt ON pt.payment_type = LTRIM(RTRIM(p.payment_type))
        JOIN dwh.DimCustomer    dc ON dc.customer_unique_id = c.customer_unique_id
                                  AND CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE)
                                      BETWEEN dc.valid_from AND dc.valid_to
        WHERE @cutoff IS NULL
           OR CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE) <= @cutoff
    ) AS s
       ON t.order_id = s.order_id AND t.payment_sequential = s.payment_sequential
    WHEN MATCHED AND (t.payment_type_key <> s.payment_type_key
                      OR t.customer_key <> s.customer_key
                      OR t.purchase_date_key <> s.purchase_date_key
                      OR t.payment_installments <> s.payment_installments
                      OR t.payment_value <> s.payment_value)
        THEN UPDATE SET t.payment_type_key = s.payment_type_key,
                        t.customer_key = s.customer_key,
                        t.purchase_date_key = s.purchase_date_key,
                        t.payment_installments = s.payment_installments,
                        t.payment_value = s.payment_value
    WHEN NOT MATCHED BY TARGET
        THEN INSERT (order_id, payment_sequential, payment_type_key, customer_key,
                     purchase_date_key, payment_installments, payment_value)
             VALUES (s.order_id, s.payment_sequential, s.payment_type_key, s.customer_key,
                     s.purchase_date_key, s.payment_installments, s.payment_value)
    OUTPUT $action INTO @changes;

    SELECT @ins = COUNT(CASE WHEN act = 'INSERT' THEN 1 END),
           @upd = COUNT(CASE WHEN act = 'UPDATE' THEN 1 END) FROM @changes;
    EXEC dwh.usp_LogStep @run_id, N'FactPayments', @ins, @upd, @start;
END;
GO

-- The incremental load now also syncs payments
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
        EXEC dwh.usp_Merge_DimDate        @run_id;
        EXEC dwh.usp_Merge_DimProduct     @run_id;
        EXEC dwh.usp_Merge_DimCustomer    @run_id, @effective_date;
        EXEC dwh.usp_Merge_DimSeller      @run_id;
        EXEC dwh.usp_Merge_DimPaymentType @run_id;
        EXEC dwh.usp_Merge_FactSales      @run_id, @cutoff;
        EXEC dwh.usp_Merge_FactPayments   @run_id, @cutoff;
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

-- The full rebuild now also clears and reloads the payment tables.
-- Payments must be deleted first because they point to DimDate and DimCustomer.
CREATE OR ALTER PROCEDURE dwh.usp_Load_All AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @run_id UNIQUEIDENTIFIER = NEWID();

    DELETE FROM dwh.FactPayments;
    DELETE FROM dwh.FactSales;
    DELETE FROM dwh.DimPaymentType;
    DELETE FROM dwh.DimDate;
    DELETE FROM dwh.DimProduct;
    DELETE FROM dwh.DimCustomer;
    DELETE FROM dwh.DimSeller;
    DBCC CHECKIDENT ('dwh.DimProduct',     RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dwh.DimCustomer',    RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dwh.DimSeller',      RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dwh.DimPaymentType', RESEED, 0) WITH NO_INFOMSGS;

    EXEC dwh.usp_Load_DimDate;
    EXEC dwh.usp_Load_DimProduct;
    EXEC dwh.usp_Load_DimCustomer;
    EXEC dwh.usp_Load_DimSeller;
    EXEC dwh.usp_Load_FactSales;

    EXEC dwh.usp_Merge_DimPaymentType @run_id;
    EXEC dwh.usp_Merge_FactPayments   @run_id;
END;
GO
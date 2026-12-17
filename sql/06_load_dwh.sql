USE OlistDW;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Load_DimDate AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATE, @end DATE;
    SELECT @start = MIN(CAST(TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2) AS DATE)),
           @end   = MAX(CAST(TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2) AS DATE))
    FROM stg.orders;

    SET @start = DATEFROMPARTS(YEAR(@start), 1, 1);    -- mở rộng ra trọn năm
    SET @end   = DATEFROMPARTS(YEAR(@end), 12, 31);

    WITH d AS (
        SELECT @start AS dt
        UNION ALL
        SELECT DATEADD(DAY, 1, dt) FROM d WHERE dt < @end
    )
    INSERT INTO dwh.DimDate (date_key, full_date, [year], [quarter], [month], month_name, day_of_week)
    SELECT CONVERT(INT, CONVERT(CHAR(8), dt, 112)), dt, YEAR(dt), DATEPART(QUARTER, dt),
           MONTH(dt), DATENAME(MONTH, dt), DATENAME(WEEKDAY, dt)
    FROM d
    OPTION (MAXRECURSION 0);
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Load_DimProduct AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dwh.DimProduct (product_id, category_name_english, weight_g)
    SELECT p.product_id,
           COALESCE(REPLACE(t.product_category_name_english, CHAR(13), ''),   -- bản dịch tiếng anh
                    NULLIF(p.product_category_name, ''),                      -- dự phòng: tên gốc
                    'unknown'),                                               -- không có danh mục
           TRY_CAST(NULLIF(REPLACE(p.product_weight_g, CHAR(13), ''), '') AS DECIMAL(10,2))
    FROM stg.products p
    LEFT JOIN stg.category_translation t
           ON t.product_category_name = p.product_category_name;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Load_DimCustomer AS
BEGIN
    SET NOCOUNT ON;
    -- Một khách (unique_id) có thể có nhiều customer_id; lấy city/state của đơn gần nhất
    INSERT INTO dwh.DimCustomer (customer_unique_id, city, state)
    SELECT customer_unique_id, customer_city, customer_state
    FROM (
        SELECT c.customer_unique_id, c.customer_city,
               REPLACE(c.customer_state, CHAR(13), '') AS customer_state,
               ROW_NUMBER() OVER (
                   PARTITION BY c.customer_unique_id
                   ORDER BY TRY_CAST(NULLIF(o.order_purchase_timestamp,'') AS DATETIME2) DESC) AS rn
        FROM stg.customers c
        LEFT JOIN stg.orders o ON o.customer_id = c.customer_id
    ) x
    WHERE rn = 1;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Load_DimSeller AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dwh.DimSeller (seller_id, city, state)
    SELECT seller_id, seller_city, REPLACE(seller_state, CHAR(13), '')
    FROM stg.sellers;
END;
GO

CREATE OR ALTER PROCEDURE dwh.usp_Load_FactSales AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dwh.FactSales (order_id, order_item_id, product_key, customer_key, seller_key,
                               purchase_date_key, order_status, price, freight_value)
    SELECT i.order_id,
           TRY_CAST(i.order_item_id AS INT),
           dp.product_key, dc.customer_key, ds.seller_key,
           CONVERT(INT, CONVERT(CHAR(8), CAST(TRY_CAST(o.order_purchase_timestamp AS DATETIME2) AS DATE), 112)),
           o.order_status,
           TRY_CAST(i.price AS DECIMAL(12,2)),
           TRY_CAST(REPLACE(i.freight_value, CHAR(13), '') AS DECIMAL(12,2))
    FROM stg.order_items i
    JOIN stg.orders      o  ON o.order_id = i.order_id
    JOIN stg.customers   c  ON c.customer_id = o.customer_id
    JOIN dwh.DimProduct  dp ON dp.product_id = i.product_id
    JOIN dwh.DimCustomer dc ON dc.customer_unique_id = c.customer_unique_id
    JOIN dwh.DimSeller   ds ON ds.seller_id = i.seller_id;
END;
GO

-- Chạy toàn bộ quy trình ETL, chạy lại bao nhiêu lần cũng được
CREATE OR ALTER PROCEDURE dwh.usp_Load_All AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dwh.FactSales;
    DELETE FROM dwh.DimDate;
    DELETE FROM dwh.DimProduct;
    DELETE FROM dwh.DimCustomer;
    DELETE FROM dwh.DimSeller;
    DBCC CHECKIDENT ('dwh.DimProduct',  RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dwh.DimCustomer', RESEED, 0) WITH NO_INFOMSGS;
    DBCC CHECKIDENT ('dwh.DimSeller',   RESEED, 0) WITH NO_INFOMSGS;

    EXEC dwh.usp_Load_DimDate;
    EXEC dwh.usp_Load_DimProduct;
    EXEC dwh.usp_Load_DimCustomer;
    EXEC dwh.usp_Load_DimSeller;
    EXEC dwh.usp_Load_FactSales;
END;
GO
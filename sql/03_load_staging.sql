-- Running this file by hand in SSMS instead:
--   1. Query menu > SQLCMD Mode (turn it on)
--   2. Uncomment the next line and put in your own folder
-- :setvar DataPath "C:\path\to\powerbi-sales-dashboard\archive"

USE OlistDW;
GO
 
TRUNCATE TABLE stg.customers;
TRUNCATE TABLE stg.orders;
TRUNCATE TABLE stg.order_items;
TRUNCATE TABLE stg.products;
TRUNCATE TABLE stg.sellers;
TRUNCATE TABLE stg.category_translation;
GO

BULK INSERT stg.customers FROM '$(DataPath)\olist_customers_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
BULK INSERT stg.orders FROM '$(DataPath)\olist_orders_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
BULK INSERT stg.order_items FROM '$(DataPath)\olist_order_items_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
BULK INSERT stg.products FROM '$(DataPath)\olist_products_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
BULK INSERT stg.sellers FROM '$(DataPath)\olist_sellers_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
BULK INSERT stg.category_translation FROM '$(DataPath)\product_category_name_translation.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
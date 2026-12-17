USE OlistDW;
GO

BULK INSERT stg.customers FROM '$(DataPath)\olist_customers_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);

BULK INSERT stg.orders FROM '$(DataPath)\olist_orders_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);

BULK INSERT stg.order_items FROM '$(DataPath)\olist_order_items_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);

BULK INSERT stg.products FROM '$(DataPath)\olist_products_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);

BULK INSERT stg.sellers FROM '$(DataPath)\olist_sellers_dataset.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);

BULK INSERT stg.category_translation FROM '$(DataPath)\product_category_name_translation.csv'
WITH (FORMAT='CSV', FIELDQUOTE='"', FIRSTROW=2, ROWTERMINATOR='0x0a', CODEPAGE='65001', TABLOCK);
GO
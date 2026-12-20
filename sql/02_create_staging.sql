USE OlistDW;
GO

DROP TABLE IF EXISTS stg.customers;
DROP TABLE IF EXISTS stg.orders;
DROP TABLE IF EXISTS stg.order_items;
DROP TABLE IF EXISTS stg.products;
DROP TABLE IF EXISTS stg.sellers;
DROP TABLE IF EXISTS stg.category_translation;
DROP TABLE IF EXISTS stg.order_payments;
GO

CREATE TABLE stg.customers (
    customer_id              NVARCHAR(50),
    customer_unique_id       NVARCHAR(50),
    customer_zip_code_prefix NVARCHAR(10),
    customer_city            NVARCHAR(100),
    customer_state           NVARCHAR(10)
);

CREATE TABLE stg.orders (
    order_id                      NVARCHAR(50),
    customer_id                   NVARCHAR(50),
    order_status                  NVARCHAR(30),
    order_purchase_timestamp      NVARCHAR(30),
    order_approved_at             NVARCHAR(30),
    order_delivered_carrier_date  NVARCHAR(30),
    order_delivered_customer_date NVARCHAR(30),
    order_estimated_delivery_date NVARCHAR(30)
);

CREATE TABLE stg.order_items (
    order_id            NVARCHAR(50),
    order_item_id       NVARCHAR(10),
    product_id          NVARCHAR(50),
    seller_id           NVARCHAR(50),
    shipping_limit_date NVARCHAR(30),
    price               NVARCHAR(30),
    freight_value       NVARCHAR(30)
);

CREATE TABLE stg.products (
    product_id                 NVARCHAR(50),
    product_category_name      NVARCHAR(100),
    product_name_lenght        NVARCHAR(20),
    product_description_lenght NVARCHAR(20),
    product_photos_qty         NVARCHAR(20),
    product_weight_g           NVARCHAR(20),
    product_length_cm          NVARCHAR(20),
    product_height_cm          NVARCHAR(20),
    product_width_cm           NVARCHAR(20)
);

CREATE TABLE stg.sellers (
    seller_id              NVARCHAR(50),
    seller_zip_code_prefix NVARCHAR(10),
    seller_city            NVARCHAR(100),
    seller_state           NVARCHAR(10)
);

CREATE TABLE stg.category_translation (
    product_category_name         NVARCHAR(100),
    product_category_name_english NVARCHAR(100)
);

CREATE TABLE stg.order_payments (
    order_id             NVARCHAR(50),
    payment_sequential   NVARCHAR(10),
    payment_type         NVARCHAR(30),
    payment_installments NVARCHAR(10),
    payment_value        NVARCHAR(30)
);
GO
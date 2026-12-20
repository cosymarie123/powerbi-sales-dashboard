USE OlistDW;
GO
DROP TABLE IF EXISTS dwh.FactPayments;
DROP TABLE IF EXISTS dwh.DimPaymentType;
DROP TABLE IF EXISTS dwh.FactSales;
DROP TABLE IF EXISTS dwh.DimDate;
DROP TABLE IF EXISTS dwh.DimProduct;
DROP TABLE IF EXISTS dwh.DimCustomer;
DROP TABLE IF EXISTS dwh.DimSeller;
GO

CREATE TABLE dwh.DimDate (
    date_key    INT         NOT NULL PRIMARY KEY,   -- dạng yyyymmdd
    full_date   DATE        NOT NULL,
    [year]      INT         NOT NULL,
    [quarter]   TINYINT     NOT NULL,
    [month]     TINYINT     NOT NULL,
    month_name  NVARCHAR(20) NOT NULL,
    day_of_week NVARCHAR(20) NOT NULL
);

CREATE TABLE dwh.DimProduct (
    product_key           INT IDENTITY(1,1) PRIMARY KEY,
    product_id            NVARCHAR(50)  NOT NULL UNIQUE,
    category_name_english NVARCHAR(100) NOT NULL,
    weight_g              DECIMAL(10,2) NULL
);

CREATE TABLE dwh.DimCustomer (
    customer_key       INT IDENTITY(1,1) PRIMARY KEY,
    customer_unique_id NVARCHAR(50) NOT NULL UNIQUE,
    city               NVARCHAR(100) NULL,
    state              NVARCHAR(10)  NULL
);

CREATE TABLE dwh.DimSeller (
    seller_key INT IDENTITY(1,1) PRIMARY KEY,
    seller_id  NVARCHAR(50) NOT NULL UNIQUE,
    city       NVARCHAR(100) NULL,
    state      NVARCHAR(10)  NULL
);

CREATE TABLE dwh.FactSales (
    order_id          NVARCHAR(50)  NOT NULL,
    order_item_id     INT           NOT NULL,
    product_key       INT           NOT NULL REFERENCES dwh.DimProduct(product_key),
    customer_key      INT           NOT NULL REFERENCES dwh.DimCustomer(customer_key),
    seller_key        INT           NOT NULL REFERENCES dwh.DimSeller(seller_key),
    purchase_date_key INT           NOT NULL REFERENCES dwh.DimDate(date_key),
    order_status      NVARCHAR(30)  NULL,
    price             DECIMAL(12,2) NOT NULL,
    freight_value     DECIMAL(12,2) NOT NULL,
    PRIMARY KEY (order_id, order_item_id)
);
GO
USE OlistDW;
GO

SELECT check_name, issue_count
FROM (
    -- 1. Trùng khóa
    SELECT 'orders: duplicate order_id' AS check_name,
           COUNT(*) - COUNT(DISTINCT order_id) AS issue_count FROM stg.orders
    UNION ALL SELECT 'customers: duplicate customer_id',
           COUNT(*) - COUNT(DISTINCT customer_id) FROM stg.customers
    UNION ALL SELECT 'products: duplicate product_id',
           COUNT(*) - COUNT(DISTINCT product_id) FROM stg.products
    UNION ALL SELECT 'sellers: duplicate seller_id',
           COUNT(*) - COUNT(DISTINCT seller_id) FROM stg.sellers
    UNION ALL SELECT 'order_items: duplicate (order_id, order_item_id)',
           COUNT(*) - (SELECT COUNT(*) FROM (SELECT DISTINCT order_id, order_item_id FROM stg.order_items) d)
           FROM stg.order_items

    -- 2. Dòng mồ côi (khóa ngoại không có bảng cha)
    UNION ALL SELECT 'order_items: order_id not in orders', COUNT(*)
           FROM stg.order_items i WHERE NOT EXISTS (SELECT 1 FROM stg.orders o WHERE o.order_id = i.order_id)
    UNION ALL SELECT 'order_items: product_id not in products', COUNT(*)
           FROM stg.order_items i WHERE NOT EXISTS (SELECT 1 FROM stg.products p WHERE p.product_id = i.product_id)
    UNION ALL SELECT 'order_items: seller_id not in sellers', COUNT(*)
           FROM stg.order_items i WHERE NOT EXISTS (SELECT 1 FROM stg.sellers s WHERE s.seller_id = i.seller_id)
    UNION ALL SELECT 'orders: customer_id not in customers', COUNT(*)
           FROM stg.orders o WHERE NOT EXISTS (SELECT 1 FROM stg.customers c WHERE c.customer_id = o.customer_id)

    -- 3. Giá trị không hợp lệ
    UNION ALL SELECT 'order_items: price null or <= 0', COUNT(*)
           FROM stg.order_items WHERE TRY_CAST(NULLIF(price,'') AS DECIMAL(12,2)) IS NULL
                                   OR TRY_CAST(price AS DECIMAL(12,2)) <= 0
    UNION ALL SELECT 'order_items: freight_value null or < 0', COUNT(*)
           FROM stg.order_items WHERE TRY_CAST(NULLIF(freight_value,'') AS DECIMAL(12,2)) IS NULL
                                   OR TRY_CAST(freight_value AS DECIMAL(12,2)) < 0
    UNION ALL SELECT 'orders: purchase timestamp invalid', COUNT(*)
           FROM stg.orders WHERE TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2) IS NULL

    -- 4. Logic ngày tháng
    UNION ALL SELECT 'orders: delivered before purchase', COUNT(*)
           FROM stg.orders
           WHERE TRY_CAST(NULLIF(order_delivered_customer_date,'') AS DATETIME2)
               < TRY_CAST(NULLIF(order_purchase_timestamp,'') AS DATETIME2)
    UNION ALL SELECT 'orders: status = delivered but no delivered date', COUNT(*)
           FROM stg.orders WHERE order_status = 'delivered'
                             AND NULLIF(order_delivered_customer_date,'') IS NULL

    -- 5. Dữ liệu danh mục sản phẩm
    UNION ALL SELECT 'products: category is null', COUNT(*)
           FROM stg.products WHERE NULLIF(product_category_name,'') IS NULL
    UNION ALL SELECT 'products: category missing in translation table', COUNT(*)
           FROM stg.products p
           WHERE NULLIF(p.product_category_name,'') IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM stg.category_translation t
                             WHERE t.product_category_name = p.product_category_name)
    UNION ALL SELECT 'products: weight is null', COUNT(*)
           FROM stg.products WHERE NULLIF(product_weight_g,'') IS NULL
) x
ORDER BY issue_count DESC;
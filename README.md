# Olist Sales Dashboard

![Tổng quan dashboard](screenshots/dashboard_overview.png)

## The data

Tôi dùng bộ dữ liệu [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) trên Kaggle, gồm khoảng 100 nghìn đơn hàng từ năm 2016 đến 2018.

Bộ dữ liệu có 9 file, tôi dùng 7 file. Bảy file này nằm sẵn trong thư mục `archive` nên clone về là chạy được:

| File | Số dòng |
|---|---|
| olist_customers_dataset.csv | 99,441 |
| olist_orders_dataset.csv | 99,441 |
| olist_order_items_dataset.csv | 112,650 |
| olist_products_dataset.csv | 32,951 |
| olist_sellers_dataset.csv | 3,095 |
| product_category_name_translation.csv | 71 |
| olist_order_payments_dataset.csv | 103,886 |

Tôi bỏ qua reviews và geolocation. Dữ liệu thanh toán vẫn được dùng, nhưng làm thành một bảng Fact thứ hai chứ không gộp vào bảng bán hàng (xem mục Thanh toán).

Dữ liệu thuộc về Olist và được chia sẻ trên Kaggle theo giấy phép CC BY-NC-SA 4.0, nên ở đây chỉ dùng để học, không dùng cho mục đích thương mại.

## How it works

```
File CSV  ->  schema stg  ->  kiểm tra chất lượng  ->  schema dwh (star)  ->  Power BI
             (BULK INSERT)      (script 04)           (stored procedure)
```

1. **Staging.** Mọi cột được nạp dưới dạng chữ trước, nên một giá trị lỗi không làm hỏng cả lần nạp. Việc ép kiểu dữ liệu được làm sau, ở bước nạp vào warehouse.
2. **Kiểm tra.** Một script chạy 17 phép kiểm tra và trả về mỗi phép một dòng kèm số dòng có vấn đề.
3. **Warehouse.** Các stored procedure tạo một bảng Fact và bốn bảng Dim. `dwh.usp_Load_All` dựng lại mọi thứ từ đầu, còn `dwh.usp_Load_Incremental` chỉ đồng bộ phần thay đổi (xem mục Incremental load).
4. **Power BI.** Báo cáo chỉ import các bảng trong `dwh` và dùng measure DAX cho mọi con số.

## Star schema

![Star schema](screenshots/star_schema_v2.png)

Một dòng trong `FactSales` là một sản phẩm trong một đơn hàng. Tôi chọn mức chi tiết này trước tiên và mọi thứ còn lại đi theo nó.

- `FactSales`: mã đơn, số thứ tự sản phẩm, giá, phí vận chuyển, trạng thái đơn, và khóa tới bốn bảng Dim
- `DimDate`: mỗi ngày một dòng, từ 2016 đến 2018
- `DimProduct`: mã sản phẩm, tên danh mục tiếng Anh, cân nặng
- `DimCustomer`: mỗi khách thật một dòng, hoặc mỗi phiên bản một dòng nếu thành phố hay bang thay đổi (xem mục the history section)
- `DimSeller`: mã người bán, thành phố, bang
- `FactPayments`: mỗi lần thanh toán của một đơn hàng một dòng, dùng chung `DimDate` và `DimCustomer` với `FactSales` (xem mục Payments)
- `DimPaymentType`: credit card, boleto, voucher, debit card

Một chi tiết đáng biết: trong bộ dữ liệu này `customer_id` được tạo theo từng đơn hàng, nên cùng một người có thể có nhiều `customer_id`. `customer_unique_id` mới xác định khách thật, vì vậy `DimCustomer` dùng cột này. Thành phố và bang lấy từ đơn hàng gần nhất của khách.

## Data quality

Trong 17 phép kiểm tra, 13 phép sạch (không trùng khóa, không khóa ngoại mồ côi, không giá âm, không đơn giao hàng trước ngày mua). Bốn phép tìm thấy vấn đề:

| Vấn đề | Số dòng | Cách tôi xử lý |
|---|---|---|
| Sản phẩm không có danh mục | 610 | Gán `unknown`. Giữ lại vì vẫn có doanh thu. |
| Danh mục không có trong bảng dịch | 13 | Dùng tên gốc tiếng Bồ Đào Nha làm dự phòng |
| Đơn `delivered` nhưng không có ngày giao | 8 | Giữ nguyên. Dashboard không dùng ngày giao. |
| Sản phẩm không có cân nặng | 2 | Để `NULL`. |

Tôi cũng đối chiếu kết quả nạp. `order_items` có 112,650 dòng và tổng giá 13,591,643.70. Bảng Fact có cùng số dòng và cùng tổng tiền, và thẻ trong Power BI hiển thị đúng con số này khi chưa áp bộ lọc ngày.

## Incremental load

Xóa hết rồi nạp lại ổn với 100 nghìn dòng nhưng sẽ không chịu nổi ở hệ thống lớn hơn, nên tôi thêm một cách nạp thứ hai: `dwh.usp_Load_Incremental`.

Mỗi bảng được đồng bộ bằng `MERGE`. Dòng mới được thêm, dòng thay đổi được cập nhật, dòng không đổi thì giữ nguyên. Mọi bước chạy trong một transaction, nên nếu một bước lỗi thì không có gì bị thay đổi. Mỗi bước ghi số dòng đã thêm và đã sửa vào `dwh.EtlLog`.

Dữ liệu Olist là dữ liệu tĩnh, nên để kiểm thử tôi thêm tham số ngày `@cutoff`. Nó khiến lần nạp chỉ nhìn thấy các đơn đến ngày đó, giống như dữ liệu đến theo từng đợt. Script `08_test_incremental.sql` xóa sạch warehouse và chạy sáu vòng:

| Vòng | Việc xảy ra | FactSales thêm | FactSales sửa | Các bảng Dim |
|---|---|---|---|---|
| 1 | Đơn đến 2017-12-31 | 51,234 | 0 | Nạp đủ (1,096 / 32,951 / 96,096 / 3,095) |
| 2 | Đơn đến 2018-06-30 | 47,075 | 0 | Không đổi |
| 3 | Toàn bộ đơn | 14,341 | 0 | Không đổi |
| 4 | Không có gì mới | 0 | 0 | Không đổi |
| 5 | Đổi một giá trong staging | 0 | 1 | Không đổi |
| 6 | Đổi giá về lại | 0 | 1 | Không đổi |

Vòng 4 là vòng tôi quan tâm nhất: chạy lại khi không có dữ liệu mới thì không có gì thay đổi, nên lặp lại bao nhiêu lần cũng an toàn. Sau vòng 6, bảng Fact có 112,650 dòng và tổng giá 13,591,643.70, giống như khi dựng lại hoàn toàn.

![ETL log](screenshots/incremental_load_log.png)

Giới hạn: các bảng staging vẫn bị xóa và nạp lại mỗi lần, nên chỉ phía warehouse là tăng dần. Với một hệ thống nguồn thật cần có cách chỉ lấy các dòng thay đổi, chẳng hạn cột ngày thay đổi hoặc change tracking.

## History of customer changes (SCD type 2)

Trước đây, nếu thành phố hoặc bang của khách thay đổi thì `DimCustomer` ghi đè và mất giá trị cũ. Khi đó doanh số năm ngoái sẽ bị tính vào bang mới. Tôi đổi dimension này để giữ lịch sử (slowly changing dimension, type 2).

Khi một khách thay đổi, dòng cũ được đóng lại (`valid_to` được đặt và `is_current` thành 0) và một dòng mới được thêm vào. `FactSales` nối mỗi dòng sản phẩm với phiên bản có hiệu lực vào ngày mua, nên các đơn cũ vẫn giữ bang cũ.

Olist không có thay đổi thật theo thời gian, nên tôi kiểm thử bằng một thay đổi mô phỏng. `10_test_scd2.sql` lấy một khách có nhiều đơn, chuyển đơn mới nhất của khách sang một bang tự đặt là `ZZ`, rồi nạp. Đây là kết quả của một khách:

| customer_key | state | valid_from | valid_to | is_current |
|---|---|---|---|---|
| 107 | RJ | 1900-01-01 | 2018-01-13 | 0 |
| 96097 | ZZ | 2018-01-14 | 9999-12-31 | 1 |

Đơn ngày 2017-07-27 của khách vẫn trỏ tới dòng RJ và đơn ngày 2018-01-14 trỏ tới dòng ZZ. Nạp lại với cùng dữ liệu thì không có gì thay đổi. Cuối script, staging được khôi phục và warehouse được dựng lại, nên tổng số vẫn như trước: 112,650 dòng, 13,591,643.70 và 96,096 dòng khách hàng.

![Kết quả SCD type 2](screenshots/scd2_result.png)

Có hai điều đáng biết. Một số đơn Olist không có dòng sản phẩm (ví dụ đơn bị hủy) và không bao giờ vào bảng Fact, nên bài test chọn một khách có đơn mới nhất có sản phẩm. Phiên bản test đầu tiên của tôi không làm vậy, nó chứng minh được dimension chạy đúng nhưng chưa chứng minh được việc đơn hàng chuyển sang phiên bản mới. Ngoài ra, nếu sau này có thay đổi thật thì measure `Customers` nên đếm `customer_unique_id` thay vì `customer_key`, vì một người giờ có thể có nhiều khóa.

## Payments

Payments là bảng Fact thứ hai, `FactPayments`, đặt cạnh `FactSales`. Một đơn hàng có thể có nhiều lần thanh toán (ví dụ thẻ cộng voucher). Nếu gộp thanh toán vào `FactSales`, mỗi sản phẩm sẽ bị lặp theo số lần thanh toán và doanh thu bị thổi phồng, nên một dòng trong `FactPayments` là một lần thanh toán của một đơn. Bảng này dùng chung `DimDate` và `DimCustomer` với bảng bán hàng và thêm một bảng nhỏ `DimPaymentType`. Nó không có sản phẩm hay người bán vì thanh toán thuộc về đơn hàng chứ không thuộc về từng sản phẩm. Nó cũng nối theo phiên bản khách hàng như mục lịch sử ở trên.

Việc load được đối chiếu: staging và `FactPayments` đều có 103,886 dòng và tổng 16,008,872.12.

Kiểm tra dữ liệu thanh toán thô tìm thấy vài dòng lạ, tôi giữ nguyên như trong souce:

| Vấn đề | Số dòng |
|---|---|
| Thanh toán có giá trị 0 | 9 |
| Loại thanh toán thiếu hoặc `not_defined` | 3 |
| Số kỳ trả góp thiếu hoặc nhỏ hơn 1 | 2 |
| Đơn hàng không có dòng thanh toán | 1 |

Không có trùng khóa, không có thanh toán của đơn không tồn tại và không có giá trị âm.

**Sales so với Payments.** Trong 98,665 đơn có mặt ở cả hai bảng, 98,362 đơn (99.7%) khớp từng đồng giữa giá cộng phí vận chuyển và số tiền khách đã trả. 264 đơn khách trả nhiều hơn, 39 đơn trả ít hơn, chênh lệch ròng khoảng 2,870, tức khoảng 0.02%. Các đơn trả góp nhiều kỳ hơn trung bình trả nhiều hơn một chút:

| Số kỳ trả góp | Số đơn | Chênh lệch trung bình |
|---|---|---|
| 1 | 47,823 | 0.00% |
| 2 đến 6 | 38,761 | 0.03% |
| 7 trở lên | 12,081 | 0.12% |

Điều này phù hợp với lãi trả góp, nhưng số tiền rất nhỏ nên tôi không coi là đã chứng minh. Tôi chưa có lời giải thích cho 39 đơn trả ít hơn.

**Khoảng chênh lớn hơn.** Tổng thanh toán (16.01M) cao hơn doanh số cộng phí vận chuyển (15.84M) khoảng 165 nghìn. Gần như toàn bộ, 162,592, đến từ 775 đơn có thanh toán nhưng không có dòng sản phẩm: 603 đơn `unavailable`, 164 đơn `canceled` và 8 đơn ở các trạng thái khác (`created`, `invoiced`, `shipped`). Các đơn này không bao giờ vào `FactSales`. Có một đơn có sản phẩm nhưng không có thanh toán.

Vì vậy, thanh toán không thể lọc theo danh mục sản phẩm hay người bán. Chỉ lọc được theo những gì hai bảng Fact cùng có: ngày, khách hàng và loại thanh toán.

## Power BI model and measures

Mô hình có hai bảng Fact (`FactSales` và `FactPayments`) và các quan hệ một-nhiều đi ra từ các bảng Dim. Hai bảng Fact không nối trực tiếp với nhau, chỉ gặp nhau qua các Dim dùng chung. `DimDate` được đánh dấu là bảng ngày. Các cột khóa được ẩn để người dùng báo cáo chỉ thấy những trường có ý nghĩa.

Các measure nằm trong một bảng riêng `_Measures`:

- Total Sales, Total Freight, Total Orders, Items Sold, Customers
- Avg Order Value
- Sales LY, Sales YoY %, Sales YTD
- Total Paid, Payments, Paid Orders, Avg Installments, Sales incl Freight (cho trang Payments)

"Total Sales" chỉ là giá sản phẩm. Phí vận chuyển là một measure riêng.

## Dashboard

Trang tổng quan có bốn thẻ KPI, doanh số theo tháng và theo năm, top 10 danh mục sản phẩm và top 10 bang. Hai slicer năm và danh mục lọc tất cả, và bấm vào một cột sẽ lọc chéo các biểu đồ còn lại.

Báo cáo được lọc từ **tháng 1/2017 đến tháng 8/2018**. Năm 2016 chỉ có vài tháng dữ liệu và bộ dữ liệu dừng ở giữa năm 2018, nên so sánh cùng kỳ năm trước của các giai đoạn đó sẽ gây hiểu nhầm. Đó là lý do dashboard hiển thị 13.54M trong khi tổng thô là 13.59M.

Số khách hàng hiển thị 95K trên dashboard so với 96,096 dòng trong `DimCustomer`. Chênh lệch này đến từ những khách có đơn không có dòng sản phẩm, nên họ không bao giờ vào bảng Fact.

Trang thứ hai, **Payments**, hiển thị tổng tiền đã thanh toán, số lần thanh toán, số đơn đã thanh toán và số kỳ trả góp trung bình, chia theo loại thanh toán và theo số kỳ trả góp, cùng với tổng thanh toán so với doanh số cộng phí vận chuyển theo tháng. Trang này có cùng bộ lọc ngày. Với giai đoạn đó, trang hiển thị 15,944,480.57 trên 103,520 lần thanh toán, khớp với cùng câu truy vấn chạy bằng SQL.

![Trang Payments](screenshots/dashboard_payments.png)

Thẻ tín dụng chiếm khoảng 74% số lần thanh toán (76,537 trên 103,520) và khoảng 78% số tiền (12.5M trên 15.9M). Đây cũng là loại duy nhất có trả góp: trung bình 3.5 kỳ, trong khi boleto, voucher và debit card luôn là 1 kỳ. Khoảng một nửa số lần thanh toán là trả một lần.

Trang này không có slicer danh mục sản phẩm. Một khoản thanh toán thuộc về đơn hàng chứ không thuộc về sản phẩm, nên không lọc được theo danh mục.

## Performance

Tôi chạy Performance Analyzer trên trang tổng quan. Mỗi truy vấn DAX mất 12 đến 14 ms, và visual chậm nhất hiển thị xong trong khoảng 130 ms. Mô hình đã nhỏ và đơn giản sẵn nên tôi không tối ưu thêm gì ngoài việc ẩn các cột không dùng. Tôi thà báo cáo đúng như vậy còn hơn bịa ra một con số trước và sau.

![Performance Analyzer](screenshots/performance_analyzer.png)

## Run it yourself

Bạn cần một SQL Server cài trên máy (bản Express là đủ) có công cụ `sqlcmd`, và Power BI Desktop để mở báo cáo.

**Cách nhanh (Windows)**

1. Clone repo. Đặt nó ở một đường dẫn ổ đĩa đơn giản như `C:\projects`, không để trong Desktop hay Documents. SQL Server tự đọc các file CSV, và tài khoản dịch vụ của nó thường không có quyền vào thư mục cá nhân.
2. Mở `run_load.bat`. Nếu instance của bạn không tên là `localhost\SQLEXPRESS`, sửa dòng `SERVER` ở đầu file.
3. Bấm đúp `run_load.bat`.

Script tự tìm thư mục `archive` nằm cạnh nó nên không phải sửa đường dẫn nào. Nó tạo database, nạp các file CSV, chạy kiểm tra chất lượng và nạp warehouse bằng cách dựng lại toàn bộ. Cuối cùng nó in số dòng của bảng Fact và tổng giá. Bạn sẽ thấy **112650** dòng và **13591643.70**. Nếu một bước lỗi, cửa sổ sẽ dừng lại và hiện thông báo lỗi.

**Step by step**

Nếu muốn tự chạy các script trong SSMS, chạy các file trong thư mục `sql/` theo thứ tự:

| Script | Việc làm |
|---|---|
| `01_create_database.sql` | Tạo database `OlistDW` và hai schema `stg`, `dwh` |
| `02_create_staging.sql` | Tạo các bảng staging |
| `03_load_staging.sql` | Nạp các file CSV. Bật SQLCMD Mode (menu Query) và đặt dòng `DataPath` ở đầu file thành đường dẫn tới thư mục `archive` của bạn. |
| `04_data_quality_checks.sql` | Trả về kết quả từng phép kiểm tra |
| `05_create_dwh_tables.sql` | Tạo các bảng star schema |
| `06_load_dwh.sql` | Tạo các procedure nạp toàn bộ |
| `07_incremental_load.sql` | Tạo bảng log ETL và các procedure nạp tăng dần (MERGE) |
| `08_test_incremental.sql` | Kiểm thử tùy chọn cho nạp tăng dần. Nó xóa sạch warehouse trước. |
| `09_scd2_dimcustomer.sql` | Thêm theo dõi lịch sử (SCD type 2) cho `DimCustomer` và cập nhật các procedure nạp |
| `10_test_scd2.sql` | Kiểm thử tùy chọn cho theo dõi lịch sử. Nó dựng lại warehouse khi chạy xong. |
| `11_payments.sql` | Tạo `DimPaymentType`, `FactPayments` và các procedure nạp, rồi đưa chúng vào cả nạp toàn bộ lẫn nạp tăng dần |
| `12_payments_checks.sql` | Kiểm tra dữ liệu thanh toán thô và so sánh thanh toán với doanh số |

Sau đó chạy `EXEC dwh.usp_Load_All;` để nạp toàn bộ, hoặc `EXEC dwh.usp_Load_Incremental;` để chỉ đồng bộ phần thay đổi.

**Reports**

Mở `powerbi/olist_sales.pbix`. Dữ liệu đã nằm sẵn trong file nên bạn xem được mà không cần database. Muốn làm mới dữ liệu, vào Transform data, rồi Data source settings và trỏ tới server của bạn.

**Nếu có sự cố**

- "Operating system error code 5" nghĩa là SQL Server không đọc được thư mục. Chuyển repo sang đường dẫn như `C:\projects`.
- "Operating system error code 32" nghĩa là một file CSV đang mở trong chương trình khác. Đóng nó lại và chạy lại script. Lần nạp xóa các bảng staging trước nên chạy lại là an toàn.
- Nếu bạn chạy `03_load_staging.sql` trực tiếp trong SSMS mà quên bật SQLCMD Mode hoặc quên đặt `DataPath`, lệnh sẽ báo không tìm thấy đường dẫn `$(DataPath)` và các bảng staging đã bị xóa sẽ trống. Chạy bằng `run_load.bat` để tránh lỗi này.

## Repository layout

```
archive/        7 file CSV mà dự án sử dụng
sql/            các script 01 đến 12
powerbi/        báo cáo Power BI (olist_sales.pbix)
screenshots/    kết quả: star schema, dashboard, hiệu năng, nhật ký ETL, SCD
run_load.bat    dựng toàn bộ từ đầu
```

## Tools

SQL Server Express 2025, T-SQL, SSMS, Power BI Desktop, DAX, draw.io, Git

## Contact

Lê Kha · [LinkedIn](https://linkedin.com/in/khapytago) · lekha19991999@gmail.com

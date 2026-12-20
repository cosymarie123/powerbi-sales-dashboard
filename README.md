# Olist Sales Dashboard

A small end-to-end BI project: raw CSV files go into SQL Server, get checked and reshaped into a star schema with T-SQL, and end up in a Power BI dashboard.

I built it to practice the part of data work I enjoy most, which is getting messy source data into a shape that people can trust and use for reporting. My day job is Oracle EBS (PL/SQL and reporting), so I wanted a project outside of Oracle that uses SQL Server and Power BI.

![Dashboard overview](screenshots/dashboard_overview.png)

## The data

I used the [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) from Kaggle. It covers roughly 100k orders placed between 2016 and 2018.

The dataset has 9 files and I used 7 of them. Those 7 are included in the `archive` folder so the project runs right after cloning:

| File | Rows |
|---|---|
| olist_customers_dataset.csv | 99,441 |
| olist_orders_dataset.csv | 99,441 |
| olist_order_items_dataset.csv | 112,650 |
| olist_products_dataset.csv | 32,951 |
| olist_sellers_dataset.csv | 3,095 |
| product_category_name_translation.csv | 71 |
| olist_order_payments_dataset.csv | 103,886 |

I left out reviews and geolocation. Payments are used too, but as a second fact table and not inside the sales table (see the Payments section).

The data belongs to Olist and is shared on Kaggle under the CC BY-NC-SA 4.0 license, so it is used here for learning only and not for commercial purposes.

## How it works

```
CSV files  ->  stg schema  ->  quality checks  ->  dwh schema (star)  ->  Power BI
              (BULK INSERT)      (04 script)        (stored procedures)
```

1. **Staging.** Every column is loaded as text first, so a bad value never breaks the load. Type conversion happens later, in the warehouse step.
2. **Checks.** A script runs 17 checks and returns one row per check with an issue count.
3. **Warehouse.** Stored procedures build one fact table and four dimensions. `dwh.usp_Load_All` rebuilds everything from scratch, and `dwh.usp_Load_Incremental` syncs only the changes (see the Incremental load section).
4. **Power BI.** The report imports the `dwh` tables only and uses DAX measures for all the numbers.

## Star schema

![Star schema](screenshots/star_schema.png)

One row in `FactSales` is one item in one order. I picked that grain first and everything else followed from it.

- `FactSales`: order id, item number, price, freight, order status, plus keys to the four dimensions
- `DimDate`: one row per day from 2016 to 2018
- `DimProduct`: product id, English category name, weight
- `DimCustomer`: one row per real customer, or one row per version if their city or state changed (see the history section)
- `DimSeller`: seller id, city, state
- `FactPayments`: one row per payment of an order, sharing `DimDate` and `DimCustomer` with `FactSales` (see the Payments section)
- `DimPaymentType`: credit card, boleto, voucher, debit card

One detail worth knowing: in this dataset `customer_id` is created per order, so the same person can have several. `customer_unique_id` identifies the actual customer, so that is what `DimCustomer` uses. City and state come from the customer's most recent order.

## Data quality

Out of 17 checks, 13 came back clean (no duplicate keys, no orphan foreign keys, no negative prices, no deliveries dated before the purchase). Four found something:

| Issue | Rows | What I did |
|---|---|---|
| Products with no category | 610 | Set to `unknown`. I kept them because they still have sales. |
| Categories missing from the translation table | 13 | Used the original Portuguese name as a fallback |
| Orders marked `delivered` with no delivery date | 8 | Left as is. The dashboard does not use delivery dates. |
| Products with no weight | 2 | Left as `NULL`. I did not want to invent a value. |

I also reconciled the load. `order_items` has 112,650 rows and a total price of 13,591,643.70. The fact table has the same row count and the same total, and the Power BI card shows the same figure before any date filter is applied.

## Incremental load

Deleting and reloading everything is fine for 100k rows, but it would not hold up on a bigger system, so I added a second way to load the warehouse: `dwh.usp_Load_Incremental`.

Each table is synced with `MERGE`. New rows are inserted, changed rows are updated, and unchanged rows are left alone. All steps run inside one transaction, so if one fails nothing is changed. Every step writes how many rows it inserted and updated into `dwh.EtlLog`.

The Olist data is static, so to test this I added a `@cutoff` date. It makes the load see only orders up to that date, which looks like data arriving in batches. `08_test_incremental.sql` empties the warehouse and runs six rounds:

| Round | What happened | FactSales inserted | FactSales updated | Dimensions |
|---|---|---|---|---|
| 1 | Orders up to 2017-12-31 | 51,234 | 0 | All loaded (1,096 / 32,951 / 96,096 / 3,095) |
| 2 | Orders up to 2018-06-30 | 47,075 | 0 | 0 changes |
| 3 | All orders | 14,341 | 0 | 0 changes |
| 4 | Nothing new | 0 | 0 | 0 changes |
| 5 | One price changed in staging | 0 | 1 | 0 changes |
| 6 | Price changed back | 0 | 1 | 0 changes |

Round 4 is the one I care about most. Running the load again with no new data changes nothing, so it is safe to repeat. After round 6 the fact table has 112,650 rows and a total price of 13,591,643.70, the same as the full rebuild.

![ETL log](screenshots/incremental_load_log.png)

Limits: the staging tables are still truncated and reloaded each time, so only the warehouse side is incremental. A real source system would need a way to pick up only changed rows, such as a change date or change tracking.

## History of customer changes (SCD type 2)

Until now, if a customer's city or state changed, `DimCustomer` would overwrite it and the old value was lost. Last year's sales would then show up under the new state. I changed the dimension to keep history (a slowly changing dimension, type 2).

When a customer changes, the old row is closed (`valid_to` is set and `is_current` becomes 0) and a new row is added. `FactSales` links each item to the version that was valid on the purchase date, so old orders keep the old state.

Olist has no real changes over time, so I tested it with a simulated one. `10_test_scd2.sql` takes a customer with several orders, moves their latest order to a made-up state `ZZ`, and loads. This is what it produced for one customer:

| customer_key | state | valid_from | valid_to | is_current |
|---|---|---|---|---|
| 107 | RJ | 1900-01-01 | 2018-01-13 | 0 |
| 96097 | ZZ | 2018-01-14 | 9999-12-31 | 1 |

Their order from 2017-07-27 still points to the RJ row and the order from 2018-01-14 points to the ZZ row. Loading again with the same data changes nothing. At the end the script puts staging back and rebuilds the warehouse, so the totals are the same as before: 112,650 rows, 13,591,643.70 and 96,096 customer rows.

![SCD type 2 result](screenshots/scd2_result.png)

Two things worth knowing. Some Olist orders have no item rows (cancelled ones, for example) and never reach the fact table, so the test picks a customer whose latest order has items. My first version of the test did not do that, and it showed the dimension working but not the orders moving to the new version. Also, if real changes ever appear, the `Customers` measure should count `customer_unique_id` instead of `customer_key`, because one person can now have several keys.

## Payments

Payments are a second fact table, `FactPayments`, next to `FactSales`. An order can have several payments (a card plus a voucher, for example). Joining payments into `FactSales` would repeat every item once per payment and inflate revenue, so one row in `FactPayments` is one payment of an order. It shares `DimDate` and `DimCustomer` with the sales table and adds a small `DimPaymentType`. It has no product or seller, because a payment belongs to an order and not to an item. It also follows the customer versions from the history section.

The load reconciles: staging and `FactPayments` both have 103,886 rows and a total of 16,008,872.12.

Checks on the raw payments found a few odd rows, which I kept as they are in the source:

| Issue | Rows |
|---|---|
| Payments with a value of 0 | 9 |
| Missing or `not_defined` payment type | 3 |
| Installments missing or below 1 | 2 |
| Orders with no payment row | 1 |

There were no duplicate keys, no payments for unknown orders and no negative values.

**Sales against payments.** For the 98,665 orders that exist in both tables, 98,362 (99.7%) match to the cent between price plus freight and what the customer paid. 264 orders paid more, 39 paid less, and the net difference is about 2,870, roughly 0.02%. Orders paid in more installments paid slightly more on average:

| Installments | Orders | Average difference |
|---|---|---|
| 1 | 47,823 | 0.00% |
| 2 to 6 | 38,761 | 0.03% |
| 7 or more | 12,081 | 0.12% |

That fits installment interest, but the amounts are tiny, so I would not call it proven. I do not have an explanation for the 39 orders that paid less.

**The bigger gap.** Total payments (16.01M) are about 165k above sales plus freight (15.84M). Nearly all of that, 162,592, comes from 775 orders that have payments but no item rows: 603 `unavailable`, 164 `canceled` and 8 in other states (`created`, `invoiced`, `shipped`). Those orders never reach `FactSales`. One order has items but no payment.

Because of this, payments cannot be sliced by product category or seller. They can only be sliced by what both fact tables share: date, customer, and payment type.

## Power BI model and measures

The model has the fact table in the middle and four one-to-many relationships coming from the dimensions. `DimDate` is marked as a date table. Key columns are hidden so report users only see fields that make sense.

Measures live in their own `_Measures` table:

- Total Sales, Total Freight, Total Orders, Items Sold, Customers
- Avg Order Value
- Sales LY, Sales YoY %, Sales YTD

"Total Sales" is the item price only. Freight is a separate measure.

## The dashboard

The overview page has four KPI cards, monthly sales by year, top 10 product categories, and top 10 states. Year and category slicers filter everything, and clicking a bar cross-filters the other visuals.

The report is filtered to **January 2017 – August 2018**. There are only a few months of data in 2016, and the dataset stops in the middle of 2018, so year-over-year numbers for those years would be misleading. That filter is why the dashboard shows 13.54M while the raw total is 13.59M.

Customers show as 95K on the dashboard against 96,096 rows in `DimCustomer`. The difference comes from customers whose orders have no item rows, so they never reach the fact table.

A second page, **Payments**, shows total paid, number of payments, paid orders and average installments, split by payment type and by number of installments, plus total paid against sales plus freight by month. It has the same date filter. For that period the page shows 15,944,480.57 over 103,520 payments, which matches the same query run in SQL.

![Payments page](screenshots/dashboard_payments.png)

Credit cards are about 74% of the payments (76,537 of 103,520) and about 78% of the money (12.5M of 15.9M). They are also the only type with installments: 3.5 on average, while boleto, voucher and debit card are always 1. Around half of all payments are made in one installment.

There is no product category slicer on this page. A payment belongs to an order and not to an item, so it cannot be filtered by category.

## Performance

I ran Performance Analyzer on the overview page. The DAX queries take 12 to 14 ms each, and the slowest visual finished in about 130 ms in total. The model was already small and simple, so I did not do any tuning beyond hiding unused columns. I would rather report that than make up a before and after number.

![Performance Analyzer](screenshots/performance_analyzer.png)

## Run it yourself

You need a local SQL Server instance (Express is fine) with the `sqlcmd` tool, and Power BI Desktop to open the report.

**The quick way (Windows)**

1. Clone the repo. Put it on a plain drive path such as `C:\projects`, not in Desktop or Documents. SQL Server reads the CSV files itself, and its service account often has no access to personal folders.
2. Open `run_load.bat`. If your instance is not called `localhost\SQLEXPRESS`, change the `SERVER` line at the top.
3. Double-click `run_load.bat`.

The script finds the `archive` folder next to itself, so there are no paths to edit. It builds the database, loads the CSV files, runs the quality checks and fills the warehouse with a full rebuild. At the end it prints the fact table row count and total price. You should see **112650** rows and **13591643.70**.

**Step by step**

If you prefer to run the scripts yourself in SSMS, run the files in `sql/` in this order:

| Script | What it does |
|---|---|
| `01_create_database.sql` | Creates the `OlistDW` database and the `stg` and `dwh` schemas |
| `02_create_staging.sql` | Creates the staging tables |
| `03_load_staging.sql` | Loads the CSV files. Turn on SQLCMD Mode (Query menu) and set the `DataPath` line at the top to your `archive` folder. |
| `04_data_quality_checks.sql` | Returns the result of each check |
| `05_create_dwh_tables.sql` | Creates the star schema tables |
| `06_load_dwh.sql` | Creates the full load procedures |
| `07_incremental_load.sql` | Creates the ETL log table and the incremental (MERGE) load procedures |
| `08_test_incremental.sql` | Optional test of the incremental load. It empties the warehouse first. |
| `09_scd2_dimcustomer.sql` | Adds history tracking (SCD type 2) to `DimCustomer` and updates the load procedures |
| `10_test_scd2.sql` | Optional test of the history tracking. It rebuilds the warehouse when it finishes. |
| `11_payments.sql` | Creates `DimPaymentType`, `FactPayments` and their load procedures, and adds them to the full and incremental loads |
| `12_payments_checks.sql` | Checks the raw payments and compares payments with sales |

Then run `EXEC dwh.usp_Load_All;` for a full load, or `EXEC dwh.usp_Load_Incremental;` to sync only what changed.

**The report**

Open `powerbi/olist_sales.pbix`. The data is already stored inside the file, so you can look around without a database. To refresh it, go to Transform data, then Data source settings, and point it to your own server.

**If something goes wrong**

- "Operating system error code 5" means SQL Server cannot read the folder. Move the repo to a path like `C:\projects`.
- "Operating system error code 32" means a CSV file is open in another program. Close it and run the script again. The load truncates the staging tables first, so re-running is safe.

## Repository layout

```
archive/        the 7 CSV files used by the project
sql/            scripts 01 to 12
powerbi/        the Power BI report (olist_sales.pbix)
screenshots/    star schema, dashboard, performance, ETL log and SCD results
run_load.bat    builds everything from scratch
```

## What I would add next

- A delivery performance page (late deliveries, average days to deliver)

## Tools

SQL Server Express 2025, T-SQL, SSMS, Power BI Desktop, DAX, draw.io, Git

## Contact

Le Kha · [LinkedIn](https://linkedin.com/in/khapytago) · lekha19991999@gmail.com
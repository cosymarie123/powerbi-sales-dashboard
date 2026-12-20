@echo off
REM Builds the whole project from scratch on a local SQL Server instance.
REM Double-click it, or run it from a terminal. Change SERVER below if your instance has another name.
REM If a step fails, the window stays open so you can read the error message.

setlocal
set "SERVER=localhost\SQLEXPRESS"
set "DATA=%~dp0archive"
set "SQLDIR=%~dp0sql"

echo Server:      %SERVER%
echo Data folder: %DATA%
echo.

echo [1/10] Creating database and schemas...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\01_create_database.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [2/10] Creating staging tables...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\02_create_staging.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [3/10] Loading CSV files into staging...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\03_load_staging.sql" -v DataPath="%DATA%" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [4/10] Running data quality checks...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\04_data_quality_checks.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [5/10] Creating warehouse tables and full load procedures...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\05_create_dwh_tables.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\06_load_dwh.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [6/10] Creating incremental load procedures and ETL log...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\07_incremental_load.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [7/10] Adding history tracking (SCD type 2) to DimCustomer...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\09_scd2_dimcustomer.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [8/10] Adding the payment tables and procedures...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\11_payments.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [9/10] Loading the warehouse...
sqlcmd -S %SERVER% -E -C -b -d OlistDW -Q "EXEC dwh.usp_Load_All; SELECT COUNT(*) AS fact_rows, SUM(price) AS fact_price FROM dwh.FactSales; SELECT COUNT(*) AS payment_rows, SUM(payment_value) AS payment_value FROM dwh.FactPayments;" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo [10/10] Checking and reconciling payments...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\12_payments_checks.sql" || (echo. & echo FAILED at this step - read the error message above & pause & exit /b 1)

echo.
echo Done. Expected: 112650 sales rows and a total price of 13591643.70
echo Optional tests: sql\08_test_incremental.sql and sql\10_test_scd2.sql (run them in SSMS)
pause
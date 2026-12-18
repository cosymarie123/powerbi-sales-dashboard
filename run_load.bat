@echo off
REM Builds the whole project from scratch on a local SQL Server instance.
REM Double-click it, or run it from a terminal. Change SERVER below if your instance has another name.

setlocal
set "SERVER=localhost\SQLEXPRESS"
set "DATA=%~dp0archive"
set "SQLDIR=%~dp0sql"

echo Server:      %SERVER%
echo Data folder: %DATA%
echo.

echo [1/6] Creating database and schemas...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\01_create_database.sql" || exit /b 1

echo [2/6] Creating staging tables...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\02_create_staging.sql" || exit /b 1

echo [3/6] Loading CSV files into staging...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\03_load_staging.sql" -v DataPath="%DATA%" || exit /b 1

echo [4/6] Running data quality checks...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\04_data_quality_checks.sql" || exit /b 1

echo [5/6] Creating warehouse tables and procedures...
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\05_create_dwh_tables.sql" || exit /b 1
sqlcmd -S %SERVER% -E -C -b -i "%SQLDIR%\06_load_dwh.sql" || exit /b 1

echo [6/6] Loading the warehouse...
sqlcmd -S %SERVER% -E -C -b -d OlistDW -Q "EXEC dwh.usp_Load_All; SELECT COUNT(*) AS fact_rows, SUM(price) AS fact_price FROM dwh.FactSales;" || exit /b 1

echo.
echo Done. Expected: 112650 rows and a total price of 13591643.70
pause

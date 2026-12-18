
IF DB_ID('OlistDW') IS NULL CREATE DATABASE OlistDW;
GO
USE OlistDW;
GO
IF SCHEMA_ID('stg') IS NULL EXEC('CREATE SCHEMA stg');   -- staging (raw data)
GO
IF SCHEMA_ID('dwh') IS NULL EXEC('CREATE SCHEMA dwh');   -- star schema
GO
-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 0b-setup-manufacturing.sql
-- Run on the Manufacturing & Supply Chain RDS SQL Server instance.
-- Connection: <manufacturing-endpoint>,1433
--
-- Prerequisites:
--   - RDS for SQL Server Standard or Enterprise edition
--   - The DMS user must have db_owner role on the database.
-- =============================================================================

-- Create the database if it does not exist
IF DB_ID('manufacturing_db') IS NULL CREATE DATABASE manufacturing_db;
GO

-- Enable MS-CDC on the database (required for DMS CDC)
EXEC msdb.dbo.rds_cdc_enable_db 'manufacturing_db';
GO

USE manufacturing_db;
GO

CREATE TABLE dbo.drug_products (
    product_id        VARCHAR(50) PRIMARY KEY,
    product_name      VARCHAR(255),
    product_line      VARCHAR(100),
    category          VARCHAR(50),
    therapeutic_area  VARCHAR(100),
    formulation       VARCHAR(50),
    regulatory_status VARCHAR(50),
    updated_at        DATETIME2 DEFAULT GETDATE()
);
GO

CREATE TABLE dbo.manufacturing_batches (
    batch_id         VARCHAR(50) PRIMARY KEY,
    product_id       VARCHAR(50),
    facility         VARCHAR(255),
    batch_size       INT,
    status           VARCHAR(50),
    yield_pct        DECIMAL(5,2),
    manufacture_date VARCHAR(50),
    expiry_date      VARCHAR(50),
    available_units  INT,
    updated_at       DATETIME2 DEFAULT GETDATE()
);
GO

EXEC sys.sp_cdc_enable_table @source_schema = 'dbo', @source_name = 'drug_products', @role_name = NULL;
EXEC sys.sp_cdc_enable_table @source_schema = 'dbo', @source_name = 'manufacturing_batches', @role_name = NULL;
GO

-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 0-setup-rds-sqlserver-tables.sql
-- Creates tables on TWO separate Amazon RDS for SQL Server instances, each
-- serving a different line of business. Run each section on the corresponding
-- instance using SQL Server Management Studio (SSMS) or a SQL client.
--
-- Prerequisites:
--   - MS-CDC must be enabled on each database for DMS ongoing replication.
--   - The DMS user must have db_owner role on each database.
-- =============================================================================


-- #############################################################################
-- INSTANCE 1: Clinical Operations RDS SQL Server
-- Connection: clinical-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / clinical_db
--
-- This instance is owned by the Clinical Operations team and manages
-- clinical trial protocols, site management, and subject enrollment data.
-- #############################################################################

-- Create the database if it does not exist
IF DB_ID('clinical_db') IS NULL CREATE DATABASE clinical_db;
GO

-- Enable MS-CDC on the database (required for DMS CDC)
EXEC msdb.dbo.rds_cdc_enable_db 'clinical_db';
GO

USE clinical_db;
GO

CREATE TABLE dbo.clinical_trials (
    trial_id               VARCHAR(50) PRIMARY KEY,
    trial_name             VARCHAR(255),
    drug_product_id        VARCHAR(50),
    phase                  VARCHAR(20),
    status                 VARCHAR(50),
    therapeutic_area       VARCHAR(100),
    principal_investigator VARCHAR(255),
    site_count             INT,
    target_enrollment      INT,
    start_date             VARCHAR(50),
    estimated_end_date     VARCHAR(50),
    updated_at             DATETIME2 DEFAULT GETDATE()
);
GO

CREATE TABLE dbo.trial_subjects (
    subject_id          VARCHAR(50) PRIMARY KEY,
    trial_id            VARCHAR(50),
    enrollment_date     VARCHAR(50),
    status              VARCHAR(50),
    cohort              VARCHAR(50),
    site_id             VARCHAR(50),
    adverse_event_count INT DEFAULT 0,
    last_visit_date     VARCHAR(50),
    updated_at          DATETIME2 DEFAULT GETDATE()
);
GO

-- Enable MS-CDC on each table
EXEC sys.sp_cdc_enable_table @source_schema = 'dbo', @source_name = 'clinical_trials', @role_name = NULL;
EXEC sys.sp_cdc_enable_table @source_schema = 'dbo', @source_name = 'trial_subjects', @role_name = NULL;
GO


-- #############################################################################
-- INSTANCE 2: Manufacturing & Supply Chain RDS SQL Server
-- Connection: manufacturing-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / manufacturing_db
--
-- This instance is owned by the Manufacturing & Supply Chain team and manages
-- drug product catalog, batch production, QA release, and inventory tracking.
-- #############################################################################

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

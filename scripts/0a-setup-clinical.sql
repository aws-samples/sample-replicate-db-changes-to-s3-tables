-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 0a-setup-clinical.sql
-- Run on the Clinical Operations RDS SQL Server instance.
-- Connection: <clinical-endpoint>,1433
--
-- Prerequisites:
--   - RDS for SQL Server Standard or Enterprise edition
--   - The DMS user must have db_owner role on the database.
-- =============================================================================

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

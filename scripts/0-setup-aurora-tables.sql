-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 0-setup-aurora-tables.sql
-- Creates tables on TWO separate Aurora PostgreSQL clusters, each serving
-- a different line of business. Run each section on the corresponding cluster.
--
-- Note: Ensure rds.logical_replication = 1 in each cluster's parameter group
--       and restart the cluster if you just enabled it.
-- =============================================================================


-- #############################################################################
-- CLUSTER 1: Clinical Operations Aurora Cluster
-- Connection: clinical-cluster.xxxxxx.<region>.rds.amazonaws.com / clinical_db
--
-- This cluster is owned by the Clinical Operations team and manages
-- clinical trial protocols, site management, and subject enrollment data.
-- #############################################################################

CREATE TABLE IF NOT EXISTS public.clinical_trials (
    trial_id               VARCHAR(50) PRIMARY KEY,
    trial_name             VARCHAR(255),
    drug_product_id        VARCHAR(50),
    phase                  VARCHAR(20),
    status                 VARCHAR(50),
    therapeutic_area       VARCHAR(100),
    principal_investigator VARCHAR(255),
    site_count             INTEGER,
    target_enrollment      INTEGER,
    start_date             VARCHAR(50),
    estimated_end_date     VARCHAR(50),
    updated_at             TIMESTAMP DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.trial_subjects (
    subject_id          VARCHAR(50) PRIMARY KEY,
    trial_id            VARCHAR(50),
    enrollment_date     VARCHAR(50),
    status              VARCHAR(50),
    cohort              VARCHAR(50),
    site_id             VARCHAR(50),
    adverse_event_count INTEGER DEFAULT 0,
    last_visit_date     VARCHAR(50),
    updated_at          TIMESTAMP DEFAULT NOW()
);

-- Required for DMS CDC to capture full before-image on updates/deletes
ALTER TABLE public.clinical_trials REPLICA IDENTITY FULL;
ALTER TABLE public.trial_subjects REPLICA IDENTITY FULL;


-- #############################################################################
-- CLUSTER 2: Manufacturing & Supply Chain Aurora Cluster
-- Connection: manufacturing-cluster.xxxxxx.<region>.rds.amazonaws.com / manufacturing_db
--
-- This cluster is owned by the Manufacturing & Supply Chain team and manages
-- drug product catalog, batch production, QA release, and inventory tracking.
-- #############################################################################

CREATE TABLE IF NOT EXISTS public.drug_products (
    product_id        VARCHAR(50) PRIMARY KEY,
    product_name      VARCHAR(255),
    product_line      VARCHAR(100),
    category          VARCHAR(50),
    therapeutic_area  VARCHAR(100),
    formulation       VARCHAR(50),
    regulatory_status VARCHAR(50),
    updated_at        TIMESTAMP DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.manufacturing_batches (
    batch_id         VARCHAR(50) PRIMARY KEY,
    product_id       VARCHAR(50),
    facility         VARCHAR(255),
    batch_size       INTEGER,
    status           VARCHAR(50),
    yield_pct        DECIMAL(5,2),
    manufacture_date VARCHAR(50),
    expiry_date      VARCHAR(50),
    available_units  INTEGER,
    updated_at       TIMESTAMP DEFAULT NOW()
);

ALTER TABLE public.drug_products REPLICA IDENTITY FULL;
ALTER TABLE public.manufacturing_batches REPLICA IDENTITY FULL;

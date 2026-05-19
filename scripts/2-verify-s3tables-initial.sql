-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- NOTE: These queries assume you have selected the S3 Tables catalog
-- (s3tablescatalog/<your-table-bucket-name>) and pharma_lakehouse database
-- in the Athena query editor. If running programmatically, fully qualify tables as:
-- "s3tablescatalog/<your-table-bucket-name>"."pharma_lakehouse"."<table_name>"

-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 2-verify-s3tables-initial.sql
-- Run in Amazon Athena after CDC propagation (~60-90 seconds).
-- These queries verify the initial data landed and demonstrate the cross-domain
-- join that would require federated queries across separate RDS SQL Server instances.
--
-- Database:       pharma_lakehouse
-- =============================================================================

-- -------------------------------------------------------
-- Verify row counts in each table
-- -------------------------------------------------------
SELECT 'clinical_trials' AS table_name, COUNT(*) AS row_count
FROM "pharma_lakehouse"."clinical_trials"
UNION ALL
SELECT 'trial_subjects', COUNT(*)
FROM "pharma_lakehouse"."trial_subjects"
UNION ALL
SELECT 'drug_products', COUNT(*)
FROM "pharma_lakehouse"."drug_products"
UNION ALL
SELECT 'manufacturing_batches', COUNT(*)
FROM "pharma_lakehouse"."manufacturing_batches";

-- Expected: clinical_trials=4, trial_subjects=7, drug_products=4, manufacturing_batches=6


-- -------------------------------------------------------
-- Cross-domain join: Trial drug supply readiness
-- This query joins data from BOTH RDS SQL Server instances — clinical trial enrollment
-- with manufacturing batch inventory — which is impossible with a single
-- single-instance query and extremely slow via federated queries at scale.
-- -------------------------------------------------------
SELECT
    ct.trial_id,
    ct.trial_name,
    ct.phase,
    ct.therapeutic_area,
    dp.product_name,
    dp.product_line,
    COALESCE(subj.enrolled_subjects, 0)                    AS enrolled_subjects,
    ct.target_enrollment,
    COALESCE(batch.total_available_units, 0)                AS total_available_units,
    COALESCE(batch.released_batches, 0)                     AS released_batches,
    COALESCE(batch.pending_qa_batches, 0)                   AS pending_qa_batches,
    COALESCE(batch.in_progress_batches, 0)                  AS in_progress_batches
FROM "pharma_lakehouse"."clinical_trials" ct
JOIN "pharma_lakehouse"."drug_products" dp
    ON ct.drug_product_id = dp.product_id
LEFT JOIN (
    SELECT trial_id, COUNT(*) AS enrolled_subjects
    FROM "pharma_lakehouse"."trial_subjects"
    GROUP BY trial_id
) subj ON ct.trial_id = subj.trial_id
LEFT JOIN (
    SELECT product_id,
           SUM(available_units) AS total_available_units,
           COUNT(CASE WHEN status = 'released' THEN 1 END) AS released_batches,
           COUNT(CASE WHEN status = 'qa-review' THEN 1 END) AS pending_qa_batches,
           COUNT(CASE WHEN status = 'in-progress' THEN 1 END) AS in_progress_batches
    FROM "pharma_lakehouse"."manufacturing_batches"
    GROUP BY product_id
) batch ON dp.product_id = batch.product_id
WHERE ct.status = 'active'
ORDER BY total_available_units ASC;

-- Expected results (initial state):
-- +---------+----------------------+-----------+----------------+--------------+---------------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | trial_id| trial_name           | phase     | therapeutic_area| product_name | product_line        | enrolled_subjects | target_enrollment | total_available_units  | released_batches| pending_qa_batches| in_progress_batches |
-- +---------+----------------------+-----------+----------------+--------------+---------------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | CT-004  | RESOLVE-2 Phase I    | Phase I   | neuroscience   | Donanemab    | Neuroscience Port.. | 1                 | 120               | 4500                  | 1               | 0                 | 0                   |
-- | CT-002  | SURPASS-5 Phase III  | Phase III | endocrinology  | Tirzepatide  | Metabolic Portfolio | 2                 | 500               | 28000                 | 1               | 1                 | 0                   |
-- | CT-001  | MONARCH-3 Phase III  | Phase III | oncology       | Abeciclib    | Oncology Portfolio  | 3                 | 800               | 95500                 | 2               | 0                 | 0                   |
-- +---------+----------------------+-----------+----------------+--------------+---------------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- Note: CT-003 (recruiting) is excluded because status != 'active'

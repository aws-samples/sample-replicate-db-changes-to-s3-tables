-- =============================================================================
-- 2-verify-s3tables-initial.sql
-- Run in Amazon Athena after CDC propagation (~60-90 seconds).
-- These queries verify the initial data landed and demonstrate the cross-domain
-- join that would require federated queries across separate Aurora clusters.
--
-- Athena catalog: s3tablescatalog/<your-table-bucket-name>
-- Database:       pharma_lakehouse
-- =============================================================================

-- -------------------------------------------------------
-- Verify row counts in each table
-- -------------------------------------------------------
SELECT 'clinical_trials' AS table_name, COUNT(*) AS row_count
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."clinical_trials"
UNION ALL
SELECT 'trial_subjects', COUNT(*)
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."trial_subjects"
UNION ALL
SELECT 'drug_products', COUNT(*)
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."drug_products"
UNION ALL
SELECT 'manufacturing_batches', COUNT(*)
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."manufacturing_batches";

-- Expected: clinical_trials=4, trial_subjects=7, drug_products=4, manufacturing_batches=6


-- -------------------------------------------------------
-- Cross-domain join: Trial drug supply readiness
-- This query joins data from BOTH Aurora clusters — clinical trial enrollment
-- with manufacturing batch inventory — which is impossible with a single
-- Aurora query and extremely slow via federated queries at scale.
-- -------------------------------------------------------
SELECT
    ct.trial_id,
    ct.trial_name,
    ct.phase,
    ct.therapeutic_area,
    dp.product_name,
    dp.product_line,
    COUNT(DISTINCT ts.subject_id)                          AS enrolled_subjects,
    ct.target_enrollment,
    COALESCE(SUM(mb.available_units), 0)                   AS total_available_units,
    COUNT(CASE WHEN mb.status = 'released' THEN 1 END)     AS released_batches,
    COUNT(CASE WHEN mb.status = 'qa-review' THEN 1 END)    AS pending_qa_batches,
    COUNT(CASE WHEN mb.status = 'in-progress' THEN 1 END)  AS in_progress_batches
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."clinical_trials" ct
JOIN "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."trial_subjects" ts
    ON ct.trial_id = ts.trial_id
JOIN "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."drug_products" dp
    ON ct.drug_product_id = dp.product_id
LEFT JOIN "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."manufacturing_batches" mb
    ON dp.product_id = mb.product_id
WHERE ct.status = 'active'
GROUP BY ct.trial_id, ct.trial_name, ct.phase, ct.therapeutic_area,
         dp.product_name, dp.product_line, ct.target_enrollment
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

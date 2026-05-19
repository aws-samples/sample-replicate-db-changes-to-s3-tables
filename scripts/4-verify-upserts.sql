-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- NOTE: These queries assume you have selected the S3 Tables catalog
-- (s3tablescatalog/<your-table-bucket-name>) and pharma_lakehouse database
-- in the Athena query editor. If running programmatically, fully qualify tables as:
-- "s3tablescatalog/<your-table-bucket-name>"."pharma_lakehouse"."<table_name>"

-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 4-verify-upserts.sql
-- Run in Amazon Athena after CDC propagation (~60-90 seconds after step 3).
-- Verifies that all upserts were captured and shows updated cross-domain results.
--
-- Database:       pharma_lakehouse
-- =============================================================================

-- -------------------------------------------------------
-- Verify upsert: CT-003 should now be 'active' (was 'recruiting')
-- -------------------------------------------------------
SELECT trial_id, trial_name, status, site_count, updated_at
FROM "pharma_lakehouse"."clinical_trials"
WHERE trial_id = 'CT-003';

-- Expected: status='active', site_count=24


-- -------------------------------------------------------
-- Verify upsert: SUB-006 should be 'enrolled' (was 'screening')
-- Verify upsert: SUB-002 should have adverse_event_count=2 (was 1)
-- Verify insert: SUB-008 and SUB-009 should exist
-- Verify delete: SUB-005 should NOT exist (withdrawn from trial)
-- -------------------------------------------------------
SELECT subject_id, trial_id, status, cohort, adverse_event_count, last_visit_date
FROM "pharma_lakehouse"."trial_subjects"
WHERE subject_id IN ('SUB-002', 'SUB-005', 'SUB-006', 'SUB-008', 'SUB-009')
ORDER BY subject_id;

-- Expected:
-- SUB-002: adverse_event_count=2, last_visit_date='2026-03-18'
-- SUB-005: SHOULD NOT APPEAR (deleted — withdrawn from trial CT-002)
-- SUB-006: status='enrolled', last_visit_date='2026-03-18'
-- SUB-008: new row, CT-001, active, treatment
-- SUB-009: new row, CT-003, enrolled, placebo


-- -------------------------------------------------------
-- Verify upsert: BATCH-004 should be 'released' (was 'qa-review')
-- Verify upsert: BATCH-005 should be 'qa-review' (was 'in-progress')
-- Verify upsert: BATCH-001 available_units reduced by 5000
-- Verify insert: BATCH-007 should exist
-- -------------------------------------------------------
SELECT batch_id, product_id, status, yield_pct, available_units
FROM "pharma_lakehouse"."manufacturing_batches"
WHERE batch_id IN ('BATCH-001', 'BATCH-004', 'BATCH-005', 'BATCH-007')
ORDER BY batch_id;

-- Expected:
-- BATCH-001: available_units=43000 (was 48000)
-- BATCH-004: status='released', available_units=29000
-- BATCH-005: status='qa-review', yield_pct=97.30, available_units=9730
-- BATCH-007: new row, PROD-004, in-progress


-- -------------------------------------------------------
-- Updated cross-domain join: Trial drug supply readiness (after upserts)
-- Compare with initial results from step 2 to see the impact of changes.
-- -------------------------------------------------------
SELECT
    ct.trial_id,
    ct.trial_name,
    ct.phase,
    ct.therapeutic_area,
    dp.product_name,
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

-- Expected results (after upserts + delete):
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | trial_id | trial_name           | phase     | therapeutic_area | product_name | enrolled_subjects | target_enrollment | total_available_units  | released_batches| pending_qa_batches| in_progress_batches |
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | CT-004   | RESOLVE-2 Phase I    | Phase I   | neuroscience     | Donanemab    | 1                 | 120               | 4500                  | 1               | 0                 | 1                   | ← BATCH-007 added (in-progress)
-- | CT-003   | EMPOWER-1 Phase II   | Phase II  | immunology       | Lebrikizumab | 2                 | 300               | 9730                  | 0               | 1                 | 0                   | ← NOW VISIBLE (was recruiting, now active). BATCH-005 moved to qa-review
-- | CT-002   | SURPASS-5 Phase III  | Phase III | endocrinology    | Tirzepatide  | 1                 | 500               | 57000                 | 2               | 0                 | 0                   | ← BATCH-004 released, SUB-005 DELETED (enrolled dropped 2→1)
-- | CT-001   | MONARCH-3 Phase III  | Phase III | oncology         | Abeciclib    | 4                 | 800               | 90500                 | 2               | 0                 | 0                   | ← SUB-008 added, BATCH-001 consumed 5000 units
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
--
-- Key changes visible in the join results (compared to initial query in step 2):
--   1. CT-003 now appears (status changed from 'recruiting' → 'active'), with 2 enrolled subjects and 9,730 available units in QA review
--   2. CT-001 enrolled_subjects increased from 3 → 4, available_units decreased from 95,500 → 90,500
--   3. CT-002 enrolled_subjects decreased from 2 → 1, available_units increased from 28,000 → 57,000, released_batches increased from 1 → 2
--   4. CT-004 in_progress_batches increased from 0 → 1

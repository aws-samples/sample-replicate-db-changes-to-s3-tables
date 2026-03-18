-- =============================================================================
-- 4-verify-upserts.sql
-- Run in Amazon Athena after CDC propagation (~60-90 seconds after step 3).
-- Verifies that all upserts were captured and shows updated cross-domain results.
--
-- Athena catalog: s3tablescatalog/<your-table-bucket-name>
-- Database:       pharma_lakehouse
-- =============================================================================

-- -------------------------------------------------------
-- Verify upsert: CT-003 should now be 'active' (was 'recruiting')
-- -------------------------------------------------------
SELECT trial_id, trial_name, status, site_count, updated_at
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."clinical_trials"
WHERE trial_id = 'CT-003';

-- Expected: status='active', site_count=24


-- -------------------------------------------------------
-- Verify upsert: SUB-006 should be 'enrolled' (was 'screening')
-- Verify upsert: SUB-002 should have adverse_event_count=2 (was 1)
-- Verify insert: SUB-008 and SUB-009 should exist
-- -------------------------------------------------------
SELECT subject_id, trial_id, status, cohort, adverse_event_count, last_visit_date
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."trial_subjects"
WHERE subject_id IN ('SUB-002', 'SUB-006', 'SUB-008', 'SUB-009')
ORDER BY subject_id;

-- Expected:
-- SUB-002: adverse_event_count=2, last_visit_date='2026-03-18'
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
FROM "s3tablescatalog/aurora-cdc-table-bucket-063337766236-us-east-1"."pharma_lakehouse"."manufacturing_batches"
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
         dp.product_name, ct.target_enrollment
ORDER BY total_available_units ASC;

-- Expected results (after upserts):
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | trial_id | trial_name           | phase     | therapeutic_area | product_name | enrolled_subjects | target_enrollment | total_available_units  | released_batches| pending_qa_batches| in_progress_batches |
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
-- | CT-004   | RESOLVE-2 Phase I    | Phase I   | neuroscience     | Donanemab    | 1                 | 120               | 4500                  | 1               | 0                 | 1                   | ← BATCH-007 added (in-progress)
-- | CT-003   | EMPOWER-1 Phase II   | Phase II  | immunology       | Lebrikizumab | 2                 | 300               | 9730                  | 0               | 1                 | 0                   | ← NOW VISIBLE (was recruiting, now active). BATCH-005 moved to qa-review
-- | CT-002   | SURPASS-5 Phase III  | Phase III | endocrinology    | Tirzepatide  | 2                 | 500               | 57000                 | 2               | 0                 | 0                   | ← BATCH-004 released, +29000 units
-- | CT-001   | MONARCH-3 Phase III  | Phase III | oncology         | Abeciclib    | 4                 | 800               | 90500                 | 2               | 0                 | 0                   | ← SUB-008 added, BATCH-001 consumed 5000 units
-- +----------+----------------------+-----------+------------------+--------------+-------------------+-------------------+-----------------------+-----------------+-------------------+---------------------+
--
-- Key changes visible in the join results:
--   1. CT-003 now appears (status changed from 'recruiting' → 'active')
--   2. CT-003 has 2 subjects (SUB-006 updated + SUB-009 inserted)
--   3. CT-001 enrolled_subjects increased from 3 → 4 (SUB-008 added)
--   4. CT-001 available_units decreased from 95500 → 90500 (BATCH-001 consumed)
--   5. CT-002 available_units increased from 28000 → 57000 (BATCH-004 released)
--   6. CT-004 now shows 1 in-progress batch (BATCH-007 emergency batch)

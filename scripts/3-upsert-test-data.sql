-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 3-upsert-test-data.sql
-- Case 2: Run upsert and update operations against Aurora to demonstrate
-- that CDC propagates changes (not just inserts) to S3 Tables.
-- Run each section on the corresponding Aurora cluster.
-- After running, wait 60-90 seconds for CDC to propagate.
-- =============================================================================


-- #############################################################################
-- CLUSTER 1: Clinical Operations Aurora Cluster
-- Connection: clinical-cluster.xxxxxx.<region>.rds.amazonaws.com / clinical_db
-- #############################################################################

-- Scenario A: Trial CT-003 moves from 'recruiting' to 'active'
UPDATE public.clinical_trials
SET status = 'active',
    site_count = 24,
    updated_at = NOW()
WHERE trial_id = 'CT-003';

-- Scenario B: Subject SUB-006 completes screening → enrolled
UPDATE public.trial_subjects
SET status = 'enrolled',
    last_visit_date = '2026-03-18',
    updated_at = NOW()
WHERE subject_id = 'SUB-006';

-- Scenario C: Subject SUB-002 reports a new adverse event
UPDATE public.trial_subjects
SET adverse_event_count = 2,
    last_visit_date = '2026-03-18',
    updated_at = NOW()
WHERE subject_id = 'SUB-002';

-- Scenario D: New subjects enrolled in CT-001 and CT-003
INSERT INTO public.trial_subjects VALUES
  ('SUB-008', 'CT-001', '2026-03-18', 'active',   'treatment', 'SITE-103', 0, '2026-03-18', NOW()),
  ('SUB-009', 'CT-003', '2026-03-18', 'enrolled', 'placebo',   'SITE-302', 0, NULL,         NOW());

-- Scenario E: Subject SUB-005 withdrawn from trial CT-002 (DELETE)
DELETE FROM public.trial_subjects WHERE subject_id = 'SUB-005';


-- #############################################################################
-- CLUSTER 2: Manufacturing & Supply Chain Aurora Cluster
-- Connection: manufacturing-cluster.xxxxxx.<region>.rds.amazonaws.com / manufacturing_db
-- #############################################################################

-- Scenario E: Batch BATCH-004 passes QA → released with available units
UPDATE public.manufacturing_batches
SET status = 'released',
    available_units = 29000,
    updated_at = NOW()
WHERE batch_id = 'BATCH-004';

-- Scenario F: Batch BATCH-005 completes manufacturing → qa-review
UPDATE public.manufacturing_batches
SET status = 'qa-review',
    yield_pct = 97.30,
    available_units = 9730,
    updated_at = NOW()
WHERE batch_id = 'BATCH-005';

-- Scenario G: New emergency batch for PROD-004 (Donanemab) due to low supply
INSERT INTO public.manufacturing_batches VALUES
  ('BATCH-007', 'PROD-004', 'Indianapolis Plant B', 10000, 'in-progress', NULL, '2026-03-18', '2028-03-18', 0, NOW());

-- Scenario H: Existing inventory consumed — set available units to post-consumption value
UPDATE public.manufacturing_batches
SET available_units = 43000,
    updated_at = NOW()
WHERE batch_id = 'BATCH-001';

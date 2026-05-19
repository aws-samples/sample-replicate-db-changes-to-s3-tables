-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 3-upsert-test-data.sql
-- Case 2: Run upsert and update operations against RDS SQL Server to
-- demonstrate that CDC propagates changes (not just inserts) to S3 Tables.
-- Run each section on the corresponding RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate.
-- =============================================================================


-- #############################################################################
-- INSTANCE 1: Clinical Operations RDS SQL Server
-- Connection: clinical-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / clinical_db
-- #############################################################################

USE clinical_db;
GO

-- Scenario A: Trial CT-003 moves from 'recruiting' to 'active'
UPDATE dbo.clinical_trials
SET status = 'active',
    site_count = 24,
    updated_at = GETDATE()
WHERE trial_id = 'CT-003';
GO

-- Scenario B: Subject SUB-006 completes screening -> enrolled
UPDATE dbo.trial_subjects
SET status = 'enrolled',
    last_visit_date = '2026-03-18',
    updated_at = GETDATE()
WHERE subject_id = 'SUB-006';
GO

-- Scenario C: Subject SUB-002 reports a new adverse event
UPDATE dbo.trial_subjects
SET adverse_event_count = 2,
    last_visit_date = '2026-03-18',
    updated_at = GETDATE()
WHERE subject_id = 'SUB-002';
GO

-- Scenario D: New subjects enrolled in CT-001 and CT-003
INSERT INTO dbo.trial_subjects VALUES
  ('SUB-008', 'CT-001', '2026-03-18', 'active',   'treatment', 'SITE-103', 0, '2026-03-18', GETDATE()),
  ('SUB-009', 'CT-003', '2026-03-18', 'enrolled', 'placebo',   'SITE-302', 0, NULL,         GETDATE());
GO


-- #############################################################################
-- INSTANCE 2: Manufacturing & Supply Chain RDS SQL Server
-- Connection: manufacturing-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / manufacturing_db
-- #############################################################################

USE manufacturing_db;
GO

-- Scenario E: Batch BATCH-004 passes QA -> released with available units
UPDATE dbo.manufacturing_batches
SET status = 'released',
    available_units = 29000,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-004';
GO

-- Scenario F: Batch BATCH-005 completes manufacturing -> qa-review
UPDATE dbo.manufacturing_batches
SET status = 'qa-review',
    yield_pct = 97.30,
    available_units = 9730,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-005';
GO

-- Scenario G: New emergency batch for PROD-004 (Donanemab) due to low supply
INSERT INTO dbo.manufacturing_batches VALUES
  ('BATCH-007', 'PROD-004', 'Indianapolis Plant B', 10000, 'in-progress', NULL, '2026-03-18', '2028-03-18', 0, GETDATE());
GO

-- Scenario H: Existing inventory consumed - reduce available units
UPDATE dbo.manufacturing_batches
SET available_units = available_units - 5000,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-001';
GO

-- DELETE: Subject SUB-005 withdrawn from trial CT-002
DELETE FROM dbo.trial_subjects WHERE subject_id = 'SUB-005';
GO

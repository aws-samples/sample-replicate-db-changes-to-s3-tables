-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 3a-upsert-clinical.sql
-- Run upsert operations on the Clinical Operations RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate to S3 Tables.
-- =============================================================================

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

-- Scenario E: Subject SUB-005 withdrawn from trial CT-002 (DELETE)
DELETE FROM dbo.trial_subjects WHERE subject_id = 'SUB-005';
GO

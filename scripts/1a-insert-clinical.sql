-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 1a-insert-clinical.sql
-- Insert initial test data into the clinical database.
-- Run on the Clinical Operations RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate to S3 Tables.
-- =============================================================================

USE clinical_db;
GO

INSERT INTO dbo.clinical_trials VALUES
  ('CT-001', 'MONARCH-3 Phase III',  'PROD-001', 'Phase III', 'active',     'oncology',      'Dr. Smith',    45, 800, '2025-01-15', '2027-06-30', GETDATE()),
  ('CT-002', 'SURPASS-5 Phase III',  'PROD-002', 'Phase III', 'active',     'endocrinology', 'Dr. Johnson',  32, 500, '2025-03-01', '2027-12-31', GETDATE()),
  ('CT-003', 'EMPOWER-1 Phase II',   'PROD-003', 'Phase II',  'recruiting', 'immunology',    'Dr. Williams', 18, 300, '2025-06-01', '2027-03-31', GETDATE()),
  ('CT-004', 'RESOLVE-2 Phase I',    'PROD-004', 'Phase I',   'active',     'neuroscience',  'Dr. Brown',     8, 120, '2025-09-01', '2026-12-31', GETDATE());
GO

INSERT INTO dbo.trial_subjects VALUES
  ('SUB-001', 'CT-001', '2025-02-10', 'active',    'treatment', 'SITE-101', 0, '2026-03-01', GETDATE()),
  ('SUB-002', 'CT-001', '2025-02-15', 'active',    'placebo',   'SITE-102', 1, '2026-02-28', GETDATE()),
  ('SUB-003', 'CT-001', '2025-03-01', 'active',    'treatment', 'SITE-101', 0, '2026-03-10', GETDATE()),
  ('SUB-004', 'CT-002', '2025-04-01', 'active',    'treatment', 'SITE-201', 0, '2026-03-05', GETDATE()),
  ('SUB-005', 'CT-002', '2025-04-10', 'active',    'control',   'SITE-202', 2, '2026-02-20', GETDATE()),
  ('SUB-006', 'CT-003', '2025-07-01', 'screening', 'treatment', 'SITE-301', 0, NULL,         GETDATE()),
  ('SUB-007', 'CT-004', '2025-10-01', 'enrolled',  'treatment', 'SITE-401', 0, '2026-01-15', GETDATE());
GO

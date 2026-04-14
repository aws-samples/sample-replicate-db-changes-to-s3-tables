-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 1-insert-test-data.sql
-- Case 1: Insert initial data into all 4 tables.
-- Run each section on the corresponding RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate to S3 Tables.
-- =============================================================================


-- #############################################################################
-- INSTANCE 1: Clinical Operations RDS SQL Server
-- Connection: clinical-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / clinical_db
-- #############################################################################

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


-- #############################################################################
-- INSTANCE 2: Manufacturing & Supply Chain RDS SQL Server
-- Connection: manufacturing-instance.xxxxxx.<region>.rds.amazonaws.com,1433 / manufacturing_db
-- #############################################################################

USE manufacturing_db;
GO

INSERT INTO dbo.drug_products VALUES
  ('PROD-001', 'Abeciclib',    'Oncology Portfolio',     'clinical', 'oncology',      'tablet',    'approved',        GETDATE()),
  ('PROD-002', 'Tirzepatide',  'Metabolic Portfolio',    'clinical', 'endocrinology', 'injection', 'approved',        GETDATE()),
  ('PROD-003', 'Lebrikizumab', 'Immunology Portfolio',   'clinical', 'immunology',    'injection', 'investigational', GETDATE()),
  ('PROD-004', 'Donanemab',    'Neuroscience Portfolio', 'clinical', 'neuroscience',  'infusion',  'investigational', GETDATE());
GO

INSERT INTO dbo.manufacturing_batches VALUES
  ('BATCH-001', 'PROD-001', 'Indianapolis Plant A', 50000, 'released',    98.50, '2025-11-01', '2027-11-01', 48000, GETDATE()),
  ('BATCH-002', 'PROD-001', 'Indianapolis Plant A', 50000, 'released',    97.20, '2026-01-15', '2028-01-15', 47500, GETDATE()),
  ('BATCH-003', 'PROD-002', 'Research Triangle',    30000, 'released',    99.10, '2025-12-01', '2027-12-01', 28000, GETDATE()),
  ('BATCH-004', 'PROD-002', 'Research Triangle',    30000, 'qa-review',   96.80, '2026-02-01', '2028-02-01',     0, GETDATE()),
  ('BATCH-005', 'PROD-003', 'Cork Ireland',         10000, 'in-progress', NULL,  '2026-03-01', '2028-03-01',     0, GETDATE()),
  ('BATCH-006', 'PROD-004', 'Indianapolis Plant B',  5000, 'released',    95.00, '2026-01-01', '2027-07-01',  4500, GETDATE());
GO

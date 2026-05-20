-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 1b-insert-manufacturing.sql
-- Insert initial test data into the manufacturing database.
-- Run on the Manufacturing & Supply Chain RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate to S3 Tables.
-- =============================================================================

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

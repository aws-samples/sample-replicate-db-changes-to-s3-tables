-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 1-insert-test-data.sql
-- Case 1: Insert initial data into all 4 tables.
-- Run each section on the corresponding Aurora cluster.
-- After running, wait 60-90 seconds for CDC to propagate to S3 Tables.
-- =============================================================================


-- #############################################################################
-- CLUSTER 1: Clinical Operations Aurora Cluster
-- Connection: clinical-cluster.xxxxxx.<region>.rds.amazonaws.com / clinical_db
-- #############################################################################

INSERT INTO public.clinical_trials VALUES
  ('CT-001', 'MONARCH-3 Phase III',  'PROD-001', 'Phase III', 'active',     'oncology',      'Dr. Smith',    45, 800, '2025-01-15', '2027-06-30', NOW()),
  ('CT-002', 'SURPASS-5 Phase III',  'PROD-002', 'Phase III', 'active',     'endocrinology', 'Dr. Johnson',  32, 500, '2025-03-01', '2027-12-31', NOW()),
  ('CT-003', 'EMPOWER-1 Phase II',   'PROD-003', 'Phase II',  'recruiting', 'immunology',    'Dr. Williams', 18, 300, '2025-06-01', '2027-03-31', NOW()),
  ('CT-004', 'RESOLVE-2 Phase I',    'PROD-004', 'Phase I',   'active',     'neuroscience',  'Dr. Brown',     8, 120, '2025-09-01', '2026-12-31', NOW());

INSERT INTO public.trial_subjects VALUES
  ('SUB-001', 'CT-001', '2025-02-10', 'active',    'treatment', 'SITE-101', 0, '2026-03-01', NOW()),
  ('SUB-002', 'CT-001', '2025-02-15', 'active',    'placebo',   'SITE-102', 1, '2026-02-28', NOW()),
  ('SUB-003', 'CT-001', '2025-03-01', 'active',    'treatment', 'SITE-101', 0, '2026-03-10', NOW()),
  ('SUB-004', 'CT-002', '2025-04-01', 'active',    'treatment', 'SITE-201', 0, '2026-03-05', NOW()),
  ('SUB-005', 'CT-002', '2025-04-10', 'active',    'control',   'SITE-202', 2, '2026-02-20', NOW()),
  ('SUB-006', 'CT-003', '2025-07-01', 'screening', 'treatment', 'SITE-301', 0, NULL,         NOW()),
  ('SUB-007', 'CT-004', '2025-10-01', 'enrolled',  'treatment', 'SITE-401', 0, '2026-01-15', NOW());


-- #############################################################################
-- CLUSTER 2: Manufacturing & Supply Chain Aurora Cluster
-- Connection: manufacturing-cluster.xxxxxx.<region>.rds.amazonaws.com / manufacturing_db
-- #############################################################################

INSERT INTO public.drug_products VALUES
  ('PROD-001', 'Abeciclib',    'Oncology Portfolio',     'clinical', 'oncology',      'tablet',    'approved',        NOW()),
  ('PROD-002', 'Tirzepatide',  'Metabolic Portfolio',    'clinical', 'endocrinology', 'injection', 'approved',        NOW()),
  ('PROD-003', 'Lebrikizumab', 'Immunology Portfolio',   'clinical', 'immunology',    'injection', 'investigational', NOW()),
  ('PROD-004', 'Donanemab',    'Neuroscience Portfolio', 'clinical', 'neuroscience',  'infusion',  'investigational', NOW());

INSERT INTO public.manufacturing_batches VALUES
  ('BATCH-001', 'PROD-001', 'Indianapolis Plant A', 50000, 'released',    98.50, '2025-11-01', '2027-11-01', 48000, NOW()),
  ('BATCH-002', 'PROD-001', 'Indianapolis Plant A', 50000, 'released',    97.20, '2026-01-15', '2028-01-15', 47500, NOW()),
  ('BATCH-003', 'PROD-002', 'Research Triangle',    30000, 'released',    99.10, '2025-12-01', '2027-12-01', 28000, NOW()),
  ('BATCH-004', 'PROD-002', 'Research Triangle',    30000, 'qa-review',   96.80, '2026-02-01', '2028-02-01',     0, NOW()),
  ('BATCH-005', 'PROD-003', 'Cork Ireland',         10000, 'in-progress', NULL,  '2026-03-01', '2028-03-01',     0, NOW()),
  ('BATCH-006', 'PROD-004', 'Indianapolis Plant B',  5000, 'released',    95.00, '2026-01-01', '2027-07-01',  4500, NOW());

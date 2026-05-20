-- Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
-- SPDX-License-Identifier: MIT-0
-- =============================================================================
-- 3b-upsert-manufacturing.sql
-- Run upsert operations on the Manufacturing RDS SQL Server instance.
-- After running, wait one to two minutes for CDC to propagate to S3 Tables.
-- =============================================================================

USE manufacturing_db;
GO

-- Scenario F: Batch BATCH-004 passes QA -> released with available units
UPDATE dbo.manufacturing_batches
SET status = 'released',
    available_units = 29000,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-004';
GO

-- Scenario G: Batch BATCH-005 completes manufacturing -> qa-review
UPDATE dbo.manufacturing_batches
SET status = 'qa-review',
    yield_pct = 97.30,
    available_units = 9730,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-005';
GO

-- Scenario H: New emergency batch for PROD-004 (Donanemab) due to low supply
INSERT INTO dbo.manufacturing_batches VALUES
  ('BATCH-007', 'PROD-004', 'Indianapolis Plant B', 10000, 'in-progress', NULL, '2026-03-18', '2028-03-18', 0, GETDATE());
GO

-- Scenario I: Existing inventory consumed - reduce available units
UPDATE dbo.manufacturing_batches
SET available_units = available_units - 5000,
    updated_at = GETDATE()
WHERE batch_id = 'BATCH-001';
GO

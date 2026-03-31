// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as s3tables from 'aws-cdk-lib/aws-s3tables';
import { Construct } from 'constructs';
import { CONFIG } from './config';

type SF = s3tables.CfnTable.SchemaFieldProperty;

const SCHEMAS: Record<string, SF[]> = {
  clinical_trials: [
    { name: 'trial_id', type: 'string', required: true },
    { name: 'trial_name', type: 'string' },
    { name: 'drug_product_id', type: 'string' },       // FK → drug_products.product_id
    { name: 'phase', type: 'string' },                  // Phase I, II, III, IV
    { name: 'status', type: 'string' },                 // recruiting, active, completed, suspended
    { name: 'therapeutic_area', type: 'string' },        // oncology, immunology, neuroscience, etc.
    { name: 'principal_investigator', type: 'string' },
    { name: 'site_count', type: 'int' },
    { name: 'target_enrollment', type: 'int' },
    { name: 'start_date', type: 'string' },
    { name: 'estimated_end_date', type: 'string' },
    { name: 'updated_at', type: 'timestamp' },
  ],
  trial_subjects: [
    { name: 'subject_id', type: 'string', required: true },
    { name: 'trial_id', type: 'string' },               // FK → clinical_trials.trial_id
    { name: 'enrollment_date', type: 'string' },
    { name: 'status', type: 'string' },                  // screening, enrolled, active, completed, withdrawn
    { name: 'cohort', type: 'string' },                  // treatment, placebo, control
    { name: 'site_id', type: 'string' },
    { name: 'adverse_event_count', type: 'int' },
    { name: 'last_visit_date', type: 'string' },
    { name: 'updated_at', type: 'timestamp' },
  ],
  drug_products: [
    { name: 'product_id', type: 'string', required: true },
    { name: 'product_name', type: 'string' },
    { name: 'product_line', type: 'string' },            // e.g. Verzenio, Mounjaro, Trulicity
    { name: 'category', type: 'string' },                // clinical, non-clinical
    { name: 'therapeutic_area', type: 'string' },
    { name: 'formulation', type: 'string' },             // tablet, injection, infusion
    { name: 'regulatory_status', type: 'string' },       // investigational, approved, withdrawn
    { name: 'updated_at', type: 'timestamp' },
  ],
  manufacturing_batches: [
    { name: 'batch_id', type: 'string', required: true },
    { name: 'product_id', type: 'string' },              // FK → drug_products.product_id
    { name: 'facility', type: 'string' },                // manufacturing site
    { name: 'batch_size', type: 'int' },                 // units produced
    { name: 'status', type: 'string' },                  // in-progress, qa-review, released, rejected
    { name: 'yield_pct', type: 'decimal(5,2)' },
    { name: 'manufacture_date', type: 'string' },
    { name: 'expiry_date', type: 'string' },
    { name: 'available_units', type: 'int' },
    { name: 'updated_at', type: 'timestamp' },
  ],
};

export class S3TablesStack extends cdk.Stack {
  public readonly tableBucketArn: string;

  constructor(scope: Construct, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    const bucket = new s3tables.CfnTableBucket(this, 'TableBucket', {
      tableBucketName: CONFIG.s3TablesBucketName,
    });
    this.tableBucketArn = bucket.attrTableBucketArn;

    const ns = new s3tables.CfnNamespace(this, 'Namespace', {
      tableBucketArn: bucket.attrTableBucketArn,
      namespace: CONFIG.s3TablesNamespace,
    });
    ns.addDependency(bucket);

    for (const t of CONFIG.tables) {
      const table = new s3tables.CfnTable(this, `Table-${t}`, {
        tableBucketArn: bucket.attrTableBucketArn,
        namespace: CONFIG.s3TablesNamespace,
        tableName: t,
        openTableFormat: 'ICEBERG',
        icebergMetadata: { icebergSchema: { schemaFieldList: SCHEMAS[t] } },
      });
      table.addDependency(ns);
    }

    new cdk.CfnOutput(this, 'TableBucketArn', { value: bucket.attrTableBucketArn });
  }
}

// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
interface DatabaseSource {
  name: string;
  endpoint: string;
  port: number;
  dbName: string;
  secretArn: string;
  securityGroupId: string;
  tables: string;
}

// Cost allocation tag applied to all resources
export const COST_TAG = { key: 'CostCenter', value: 'cdc-s3tables-poc' };

export const CONFIG = {
  account: '<your-account-id>',
  region: '<your-region>',

  // VPC / Networking
  vpcId: '<your-vpc-id>',
  subnetIds: ['<subnet-az1>', '<subnet-az2>'],
  kinesisVpceSecurityGroupId: '<kinesis-vpce-sg-id>',
  secretsManagerVpceSecurityGroupId: '<secretsmanager-vpce-sg-id>',

  // Database sources (Amazon RDS for SQL Server)
  dmsEngineName: 'sqlserver',
  databaseSources: [
    {
      name: 'clinical',
      endpoint: '<clinical-rds-endpoint>',
      port: 1433,
      dbName: 'clinical_db',
      secretArn: '<clinical-secret-arn>',
      securityGroupId: '<clinical-rds-sg-id>',
      tables: 'dbo.clinical_trials,dbo.trial_subjects',
    },
    {
      name: 'manufacturing',
      endpoint: '<manufacturing-rds-endpoint>',
      port: 1433,
      dbName: 'manufacturing_db',
      secretArn: '<manufacturing-secret-arn>',
      securityGroupId: '<manufacturing-rds-sg-id>',
      tables: 'dbo.drug_products,dbo.manufacturing_batches',
    },
  ] as DatabaseSource[],

  // Kinesis
  kinesisStreamName: 'cdc-s3tables-stream',
  kinesisShardCount: 2,
  kinesisRetentionHours: 24,

  // DMS
  dmsInstanceClass: 'dms.t3.medium',
  dmsEngineVersion: '3.5.4',
  dmsAllocatedStorage: 50,
  dmsSubnetGroupName: 'cdc-dms-subnet-group',
  dmsSecretsRoleName: 'dms-secrets-access-role',
  dmsKinesisRoleName: 'dms-kinesis-target-role',

  // Lambda
  lambdaFunctionName: 'firehose-dms-transform',
  lambdaTimeoutSeconds: 60,
  lambdaMemorySize: 256,
  lambdaReservedConcurrency: 10,

  // S3 Tables
  s3TablesBucketName: '<your-s3-table-bucket-name>',
  s3TablesNamespace: 'pharma_lakehouse',
  tables: ['clinical_trials', 'trial_subjects', 'drug_products', 'manufacturing_batches'] as const,
  tableKeys: {
    clinical_trials: 'trial_id',
    trial_subjects: 'subject_id',
    drug_products: 'product_id',
    manufacturing_batches: 'batch_id',
  } as Record<string, string>,

  // Firehose
  firehoseDeliveryStreamName: 'kinesis-to-s3tables-firehose',
  firehoseRoleName: 'firehose-kinesis-s3tables-role',
  firehoseBackupBucket: '<your-firehose-backup-bucket-name>',
  firehoseBufferIntervalSeconds: 60,
  firehoseBufferSizeMb: 1,
};

// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
interface AuroraSource {
  name: string;
  endpoint: string;
  port: number;
  dbName: string;
  user: string;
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

  // Aurora sources
  auroraSources: [
    {
      name: 'clinical',
      endpoint: '<clinical-cluster-endpoint>',
      port: 5432,
      dbName: 'clinical_db',
      user: 'dbadmin',
      secretArn: '<clinical-secret-arn>',
      securityGroupId: '<clinical-aurora-sg-id>',
      tables: 'public.clinical_trials,public.trial_subjects',
    },
    {
      name: 'manufacturing',
      endpoint: '<manufacturing-cluster-endpoint>',
      port: 5432,
      dbName: 'manufacturing_db',
      user: 'dbadmin',
      secretArn: '<manufacturing-secret-arn>',
      securityGroupId: '<manufacturing-aurora-sg-id>',
      tables: 'public.drug_products,public.manufacturing_batches',
    },
  ] as AuroraSource[],

  // Kinesis
  kinesisStreamName: 'aurora-cdc-stream',
  kinesisShardCount: 2,
  kinesisRetentionHours: 24,

  // DMS
  dmsInstanceClass: 'dms.t3.medium',
  dmsEngineVersion: '3.5.4',
  dmsAllocatedStorage: 50,
  dmsSubnetGroupName: 'aurora-cdc-dms-subnet-group',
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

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
  account: '063337766236',
  region: 'us-east-1',

  // VPC / Networking
  vpcId: 'vpc-06d31004a0ac2b8de',
  subnetIds: ['subnet-0215dd02b9e3edbde', 'subnet-0ad591a7a23c94b6c'],

  // Aurora sources
  auroraSources: [
    {
      name: 'clinical',
      endpoint: 'aurora-cdc-rds-auroracluster-l1vzx1j2gxdb.cluster-crkeeemtkh5z.us-east-1.rds.amazonaws.com',
      port: 5432,
      dbName: 'clinical_db',
      user: 'dbadmin',
      secretArn: 'arn:aws:secretsmanager:us-east-1:063337766236:secret:aurora-cdc-credentials-25ImGm',
      securityGroupId: 'sg-06df333226cad343e',
      tables: 'public.clinical_trials,public.trial_subjects',
    },
    {
      name: 'manufacturing',
      endpoint: 'aurora-cdc-rds-auroracluster-l1vzx1j2gxdb.cluster-crkeeemtkh5z.us-east-1.rds.amazonaws.com',
      port: 5432,
      dbName: 'manufacturing_db',
      user: 'dbadmin',
      secretArn: 'arn:aws:secretsmanager:us-east-1:063337766236:secret:aurora-cdc-credentials-25ImGm',
      securityGroupId: 'sg-06df333226cad343e',
      tables: 'public.drug_products,public.manufacturing_batches',
    },
  ] as AuroraSource[],

  // Kinesis
  kinesisStreamName: 'aurora-cdc-stream',
  kinesisShardCount: 2,
  kinesisRetentionHours: 24,

  // DMS
  dmsInstanceClass: 'dms.t3.medium',
  dmsEngineVersion: '3.5.3',
  dmsAllocatedStorage: 50,
  dmsSubnetGroupName: 'aurora-cdc-dms-subnet-group',
  dmsSecretsRoleName: 'dms-secrets-access-role',
  dmsKinesisRoleName: 'dms-kinesis-target-role',

  // Lambda
  lambdaFunctionName: 'firehose-dms-transform',
  lambdaTimeoutSeconds: 60,
  lambdaMemorySize: 256,

  // S3 Tables
  s3TablesBucketName: 'aurora-cdc-table-bucket-063337766236-us-east-1',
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
  firehoseBackupBucket: 'firehose-backup-063337766236-us-east-1',
  firehoseBufferIntervalSeconds: 60,
  firehoseBufferSizeMb: 1,
};

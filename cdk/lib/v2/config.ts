interface AuroraSource {
  name: string;                // logical name, e.g. 'cluster-a'
  endpoint: string;
  port: number;
  dbName: string;
  user: string;
  secretArn: string;
  securityGroupId: string;
  tables: string;              // comma-separated, e.g. 'public.orders,public.products'
}

export const CONFIG = {
  account: '063337766236',
  region: 'us-east-1',

  // VPC / Networking
  vpcId: 'vpc-06d31004a0ac2b8de',
  subnetIds: ['subnet-0215dd02b9e3edbde', 'subnet-0ad591a7a23c94b6c'],

  // Aurora sources — same cluster, different databases (for testing)
  auroraSources: [
    {
      name: 'source-a',
      endpoint: 'aurora-cdc-rds-auroracluster-l1vzx1j2gxdb.cluster-crkeeemtkh5z.us-east-1.rds.amazonaws.com',
      port: 5432,
      dbName: 'cdcdemo',
      user: 'dbadmin',
      secretArn: 'arn:aws:secretsmanager:us-east-1:063337766236:secret:aurora-cdc-credentials-25ImGm',
      securityGroupId: 'sg-06df333226cad343e',
      tables: 'public.orders,public.products',
    },
    {
      name: 'source-b',
      endpoint: 'aurora-cdc-rds-auroracluster-l1vzx1j2gxdb.cluster-crkeeemtkh5z.us-east-1.rds.amazonaws.com',
      port: 5432,
      dbName: 'cdcdemo2',
      user: 'dbadmin',
      secretArn: 'arn:aws:secretsmanager:us-east-1:063337766236:secret:aurora-cdc-credentials-25ImGm',
      securityGroupId: 'sg-06df333226cad343e',
      tables: 'public.orders,public.products',
    },
  ] as AuroraSource[],

  // Kinesis
  kinesisStreamName: 'aurora-cdc-stream',
  kinesisShardCount: 2,

  // DMS
  dmsInstanceClass: 'dms.t3.medium',

  // S3 Tables
  s3TablesBucketName: 'aurora-cdc-table-bucket-063337766236-us-east-1',
  s3TablesNamespace: 'aurora_cdc',
  tables: ['orders', 'products'] as const,
  tableKeys: { orders: 'order_id', products: 'product_id' } as Record<string, string>,

  // Firehose
  firehoseBackupBucket: 'firehose-backup-063337766236-us-east-1',
};

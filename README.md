# Replicate database changes to Amazon S3 Tables using AWS DMS, Amazon Kinesis Data Streams, and Amazon Data Firehose

This repository contains the companion code for the AWS Big Data Blog post of the same name.

## Overview

A fully managed CDC pipeline that replicates row-level changes from relational databases into Apache Iceberg tables in Amazon S3 Tables. The pipeline uses AWS DMS, Amazon Kinesis Data Streams, AWS Lambda, and Amazon Data Firehose - no custom streaming code required.

The walkthrough uses Amazon RDS for SQL Server, but the architecture works with any DMS-supported source (Oracle, MySQL, PostgreSQL, self-managed databases).

![Architecture Diagram](rds-cdc-s3tables-architecture.png)

## How it works

1. **RDS for SQL Server** captures row-level changes using MS-CDC
2. **AWS DMS** reads the change stream and publishes events to a shared Kinesis data stream
3. **Amazon Data Firehose** consumes from Kinesis and invokes a Lambda transform
4. **AWS Lambda** maps DMS CDC format to Iceberg-compatible records with routing metadata (destination table + operation type)
5. **Firehose** writes transformed records to Apache Iceberg tables in S3 Tables
6. **AWS Glue Data Catalog + Lake Formation** manage metadata and federated catalog access
7. **Amazon Athena** (or Redshift, SageMaker Unified Studio) queries across all domains

A single Lambda function routes CDC events from multiple source tables through one Firehose delivery stream, eliminating per-table infrastructure.

## Prerequisites

- AWS account with [S3 Tables integration](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables-integrating-aws.html) enabled
- Amazon RDS for SQL Server (**Standard** or **Enterprise** edition - Express/Web do not support MS-CDC)
- VPC with at least two subnets in different AZs
- VPC interface endpoints for Kinesis Data Streams and Secrets Manager
- The `dms-vpc-role` IAM role
- AWS CDK v2, Node.js 18+, AWS CLI v2

## Deployment

### Step 1: Create databases and tables

Run `scripts/0a-setup-clinical.sql` on the clinical instance and `scripts/0b-setup-manufacturing.sql` on the manufacturing instance. The scripts create the databases if they don't exist, enable MS-CDC, and create the tables.

### Step 2: Configure and deploy

Create Secrets Manager secrets for each database:

```bash
aws secretsmanager create-secret \
  --name cdc-sqlserver-clinical-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-rds-endpoint>","port":1433,"dbname":"clinical_db"}'

aws secretsmanager create-secret \
  --name cdc-sqlserver-manufacturing-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-rds-endpoint>","port":1433,"dbname":"manufacturing_db"}'
```

Update `cdk/lib/v2/config.ts` with your environment values:

```typescript
export const CONFIG = {
  account: '<your-account-id>',
  region: '<your-region>',
  vpcId: '<your-vpc-id>',
  subnetIds: ['<subnet-1>', '<subnet-2>'],
  kinesisVpceSecurityGroupId: '<kinesis-vpce-sg-id>',
  secretsManagerVpceSecurityGroupId: '<secretsmanager-vpce-sg-id>',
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
  ],
  s3TablesBucketName: '<your-table-bucket-name>',
  s3TablesNamespace: 'pharma_lakehouse',
  // ... remaining config
};
```

Deploy all stacks except Firehose (which requires Lake Formation setup first):

```bash
cd cdk
npm install
npx cdk deploy CdcKinesisStream CdcDms CdcS3Tables CdcLambdaTransform CdcFirehoseRole
```

| Stack | What it creates |
|-------|-----------------|
| `CdcKinesisStream` | Kinesis data stream with encryption at rest |
| `CdcDms` | DMS replication instances, source/target endpoints, replication tasks, security groups |
| `CdcS3Tables` | S3 table bucket, namespace, 4 Iceberg tables |
| `CdcLambdaTransform` | Lambda function for CDC transformation and routing |
| `CdcFirehoseRole` | IAM role with Kinesis, S3 Tables, Glue, Lake Formation permissions |
| `CdcFirehose` | Firehose delivery stream with Iceberg destination, backup S3 bucket |

### Step 3: Enable S3 Tables integration with Lake Formation

This step must be completed **before** deploying `CdcFirehose`. The S3 Tables federated catalog requires Lake Formation registration for Firehose to access tables through the Glue Data Catalog.

```bash
# Edit scripts/setup-lakeformation-grants.sh and replace <your-region>,
# <your-account-id>, and <your-s3-table-bucket-name> with your values.
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh
```

The script:
1. Registers S3 Tables with Lake Formation (`register-resource --with-federation`)
2. Grants the Firehose role access to the S3 Tables catalog database and tables

You must be a [Lake Formation administrator](https://docs.aws.amazon.com/lake-formation/latest/dg/getting-started-setup.html#create-data-lake-admin) to run this.

### Step 4: Deploy Firehose and start replication

```bash
npx cdk deploy CdcFirehose

# Test connections
aws dms test-connection --replication-instance-arn <arn> --endpoint-arn <arn>

# Start replication
aws dms start-replication-task --replication-task-arn <arn> --start-replication-task-type start-replication
```

## DMS event transformation

The Lambda converts DMS CDC format into Firehose Iceberg format:

```json
// DMS output
{"data": {"trial_id": "CT-001", ...}, "metadata": {"operation": "insert", "schema-name": "dbo", "table-name": "clinical_trials"}}

// Lambda output (Firehose Iceberg format)
{"data": {"trial_id": "CT-001", ...}, "metadata": {"otfMetadata": {"destinationDatabaseName": "pharma_lakehouse", "destinationTableName": "clinical_trials", "operation": "insert"}}}
```

| DMS operation | Firehose operation |
|---------------|-------------------|
| `load` | `insert` |
| `insert` | `insert` |
| `update` | `update` |
| `delete` | `delete` |

Control records (`record-type: control`) are dropped.

## Cleanup

```bash
cd cdk
npx cdk destroy --all

aws secretsmanager delete-secret --secret-id cdc-sqlserver-clinical-credentials --force-delete-without-recovery
aws secretsmanager delete-secret --secret-id cdc-sqlserver-manufacturing-credentials --force-delete-without-recovery
```

## Security

See the blog post for detailed security considerations. Key points:

- Database credentials stored in Secrets Manager (no plaintext in templates)
- DMS runs in private subnets, accesses Kinesis/Secrets Manager via VPC endpoints
- DMS security group egress restricted to ports 1433 and 443
- S3 Tables access controlled through Lake Formation
- Firehose backup bucket enforces SSL, encryption, versioning, Block Public Access
- Lambda has reserved concurrency to prevent unbounded scaling
- All resources tagged for cost allocation

## License

MIT-0. See [LICENSE](LICENSE).

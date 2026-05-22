# Replicate database changes to Amazon S3 Tables using AWS DMS, Amazon Kinesis Data Streams, and Amazon Data Firehose

## Overview
Organizations running transactional workloads on Amazon RDS or self-managed databases increasingly need to replicate operational data into analytics platforms without impacting production performance. A unified lakehouse approach using Amazon S3 Tables (managed Apache Iceberg) consolidates data from isolated database instances into a single catalog, enabling cross-domain analytics with standard SQL.

Until recently, achieving this required continuously running custom Spark streaming jobs on AWS Glue or Amazon EMR, leading to high compute costs and ongoing engineering effort. Amazon Data Firehose now supports Apache Iceberg as a native destination, eliminating the need for custom code.

This solution provides a fully managed CDC pipeline that replicates row-level changes from relational databases into Apache Iceberg tables in Amazon S3 Tables using AWS Database Migration Service (AWS DMS), Amazon Kinesis Data Streams, AWS Lambda, and Amazon Data Firehose. The walkthrough uses Amazon RDS for SQL Server, but the architecture works with any DMS-supported source including Amazon RDS for Oracle, Amazon Aurora PostgreSQL, and self-managed databases.

### CDC Pipeline

![Architecture Diagram](rds-cdc-s3tables-architecture.png)

## Architecture

The pipeline consists of six components working together:

Amazon RDS for SQL Server — Source databases for different business domains (for example, Clinical Operations and Manufacturing). MS-CDC is enabled, allowing AWS DMS to read the transaction log and capture row-level changes without impacting transactional workloads.

AWS Database Migration Service (AWS DMS) — Dedicated replication instances ingest CDC events from each database instance and publish them to a central streaming layer. DMS securely retrieves database credentials from AWS Secrets Manager and enables reliable change capture.

Amazon Kinesis Data Streams — A shared ingestion stream that receives CDC events from all DMS tasks. It acts as a durable, ordered buffer, decoupling upstream change capture from downstream processing while preserving event sequencing.

AWS Lambda (Transformation Layer) — Invoked by Amazon Data Firehose to process incoming records. It transforms DMS CDC events into Apache Iceberg-compatible format by extracting payloads, mapping operation types (insert, update, delete), filtering control records, and enriching each record with routing metadata.

Amazon Data Firehose — Fully managed delivery service that consumes data from Kinesis Data Streams, applies Lambda-based transformations, and writes records into Apache Iceberg tables. It also handles failed record delivery to an S3 backup bucket for durability and troubleshooting.

Access Governance (AWS Lake Formation + AWS Glue Data Catalog) — Provides centralized governance and metadata management. Lake Formation enforces fine-grained access control, while the Glue Data Catalog maintains table definitions and schema metadata for the Iceberg tables.

Amazon S3 Tables (Apache Iceberg) with Amazon Athena — The storage and analytics layer. Data is written into Iceberg tables within a unified namespace (for example, pharma_lakehouse), supporting ACID transactions, schema evolution, and row-level operations. Amazon Athena enables direct querying for cross-domain analytics.

## Deployment

### Prerequisites

- An AWS account with the [S3 Tables integration with AWS analytics services](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables-integrating-aws.html) enabled in your target region
- Amazon RDS for SQL Server instances (**Standard** or **Enterprise** edition - Web and Express editions do not support MS-CDC) with MS-CDC enabled
- A VPC with at least two subnets in different Availability Zones (required for DMS replication subnet groups)
- VPC interface endpoints for Amazon Kinesis Data Streams and AWS Secrets Manager
- The `dms-vpc-role` IAM role for AWS DMS VPC management
- AWS Cloud Development Kit (AWS CDK) v2, Node.js 18+, AWS Command Line Interface (AWS CLI) v2

### Step 1: Create databases and tables

Run `scripts/0a-setup-clinical.sql` on the clinical instance and `scripts/0b-setup-manufacturing.sql` on the manufacturing instance

### Step 2: Configure and deploy

Create a Secrets Manager secret for each source database:

```bash
aws secretsmanager create-secret \
  --name cdc-sqlserver-clinical-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-rds-endpoint>","port":1433,"dbname":"clinical_db"}'
aws secretsmanager create-secret \
  --name cdc-sqlserver-manufacturing-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-rds-endpoint>","port":1433,"dbname":"manufacturing_db"}'
```

Note the secret ARNs — you need them in config.ts.


Open `cdk/lib/v2/config.ts` and update the configuration values to match your environment:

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


```bash
# Update cdk/lib/v2/config.ts with your environment values
cd cdk
npm install
npx cdk deploy CdcKinesisStream CdcDms CdcS3Tables CdcLambdaTransform CdcFirehoseRole
```

> **Note:** Deploy `CdcFirehose` separately after completing Step 3 (Lake Formation setup).

This deploys 6 stacks in dependency order:

| Stack | Resources |
|-------|-----------|
| `CdcKinesisStream` | Kinesis Data Stream (shared by all DMS tasks) |
| `CdcDms` | DMS replication instances, RDS SQL Server source endpoints (Secrets Manager), Kinesis target endpoint, replication tasks, IAM roles, security groups with egress restricted to ports 1433 and 443 |
| `CdcS3Tables` | S3 table bucket, namespace, 4 Iceberg tables with schemas |
| `CdcLambdaTransform` | Lambda function for DMS CDC event transformation and routing |
| `CdcFirehoseRole` | Firehose IAM role with Kinesis, S3 Tables, Glue, Lake Formation permissions |
| `CdcFirehose` | Firehose delivery stream (Kinesis source → Lambda transform → Iceberg destination), backup S3 bucket |

All resources are tagged with `CostCenter: cdc-s3tables-poc` for cost allocation tracking.

### Step 3: Enable S3 Tables integration with Lake Formation

> **Important:** This step must be completed BEFORE deploying the `CdcFirehose` stack.
> The S3 Tables federated catalog requires Lake Formation resource registration
> for Firehose to access tables through the Glue Data Catalog.

```bash
# Edit scripts/setup-lakeformation-grants.sh and replace <your-region>,
# <your-account-id>, and <your-s3-table-bucket-name> with your values.
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh
```

This script performs two actions:
1. **Registers S3 Tables with Lake Formation** (`register-resource --with-federation`) — one-time per-region setup that enables the federated catalog
2. **Grants Lake Formation permissions** to the Firehose role on the database and tables

**Prerequisites:**
- You must be a [Lake Formation admin](https://docs.aws.amazon.com/lake-formation/latest/dg/getting-started-setup.html#create-data-lake-admin)
- The `S3TablesRoleForLakeFormation` service role must exist (created automatically when you first enable S3 Tables integration via the [Lake Formation console](https://docs.aws.amazon.com/lake-formation/latest/dg/enable-s3-tables-catalog-integration.html))
- Data Lake Settings must use empty `CreateDatabaseDefaultPermissions` and `CreateTableDefaultPermissions` (not the legacy `IAM_ALLOWED_PRINCIPALS` defaults)

### Step 4: Deploy Firehose and start replication

```bash
# Deploy the Firehose delivery stream (requires Step 3 to be complete)
npx cdk deploy CdcFirehose

# Test DMS endpoint connections
aws dms test-connection --replication-instance-arn <instance-arn> --endpoint-arn <endpoint-arn>

# Start replication tasks
aws dms start-replication-task --replication-task-arn <task-arn> --start-replication-task-type start-replication
```

## How It Works

### DMS Event Transformation

The Lambda function converts DMS CDC format:

```json
{
  "data": {
    "trial_id": "CT-001",
    "trial_name": "MONARCH-3 Phase III",
    "status": "active",
    "therapeutic_area": "oncology"
  },
  "metadata": {
    "record-type": "data",
    "operation": "insert",
    "schema-name": "dbo",
    "table-name": "clinical_trials",
    "timestamp": "2026-03-18T06:30:00.000000Z"
  }
}
```

Into a flattened record with routing metadata:

```json
{
  "data": {
    "trial_id": "CT-001",
    "trial_name": "MONARCH-3 Phase III",
    "status": "active",
    "therapeutic_area": "oncology"
  },
  "metadata": {
    "otfMetadata": {
      "destinationDatabaseName": "pharma_lakehouse",
      "destinationTableName": "clinical_trials",
      "operation": "insert"
    }
  }
}
```

### Operation Mapping

| DMS Operation | Meaning | Firehose Operation |
|---------------|---------|-------------------|
| `load` | Full-load (initial snapshot) | `insert` |
| `insert` | New row | `insert` |
| `update` | Row modified | `update` |
| `delete` | Row removed | `delete` |

Control records (`record-type: control`) such as `create-table` events are dropped by the Lambda function.

## Cleanup

```bash
# Delete CDK stacks
cd cdk
npx cdk destroy --all

# Delete Secrets Manager secrets (if created manually)
aws secretsmanager delete-secret --secret-id cdc-sqlserver-clinical-credentials --force-delete-without-recovery
aws secretsmanager delete-secret --secret-id cdc-sqlserver-manufacturing-credentials --force-delete-without-recovery
```

## Security

- Database credentials are stored in AWS Secrets Manager — DMS is configured to read them via `MicrosoftSqlServerSettings` with a dedicated IAM role scoped to only the required secrets
- No plaintext passwords in CDK templates or CloudFormation outputs
- DMS replication instances run in private subnets with no public access
- DMS accesses Kinesis and Secrets Manager through VPC endpoints (no internet access required)
- All IAM roles are designed to follow least-privilege principles
- S3 Tables access is controlled through Lake Formation permissions
- Firehose backup bucket enforces SSL and has server access logging enabled
- All resources are tagged with a cost allocation tag for governance
- Kinesis Data Streams provides encryption at rest by default
- Lambda transform has reserved concurrency configured to prevent unbounded scaling

## Production Hardening

This solution is a reference architecture. The following recommendations should be addressed before production use.

### 1. DMS Security Group Egress Restriction

The DMS security group currently allows all outbound traffic (`allowAllOutbound: true`). In production, restrict egress to only the required destinations:

```typescript
const dmsSg = new ec2.SecurityGroup(this, 'DmsSg', {
  vpc,
  description: 'Security group for DMS replication instances',
  allowAllOutbound: false, // Restrict outbound
});

// SQL Server
dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(1433), 'SQL Server');

// VPC endpoints for Kinesis and Secrets Manager (HTTPS)
dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(443), 'HTTPS to VPC endpoints');
```

> **Caution:** If any required port or destination is missed, DMS tasks will fail silently. Validate connectivity with `aws dms test-connection` after applying egress restrictions.

### 2. Secrets Manager Automatic Rotation

Enable automatic rotation of database credentials. This requires a rotation Lambda function:

```bash
aws secretsmanager rotate-secret \
  --secret-id cdc-sqlserver-clinical-credentials \
  --rotation-lambda-arn <rotation-lambda-arn> \
  --rotation-rules AutomaticallyAfterDays=30
```

See [Rotating AWS Secrets Manager secrets](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotating-secrets.html) for setup details. Ensure the rotation Lambda has network access to the database instance and that DMS tasks handle credential refresh gracefully.

### 3. Lake Formation Consumer Access Controls

The pipeline grants the Firehose role write access to S3 Tables, but does not define read access for downstream consumers. In production, grant per-team, per-table permissions:

```bash
# Grant the analytics team read access to clinical tables only
aws lakeformation grant-permissions \
  --principal DataLakePrincipalIdentifier=arn:aws:iam::<account>:role/AnalyticsTeamRole \
  --resource '{"Table":{"CatalogId":"<account>:s3tablescatalog/<bucket>","DatabaseName":"pharma_lakehouse","Name":"clinical_trials"}}' \
  --permissions SELECT DESCRIBE

# Grant the supply chain team read access to manufacturing tables only
aws lakeformation grant-permissions \
  --principal DataLakePrincipalIdentifier=arn:aws:iam::<account>:role/SupplyChainTeamRole \
  --resource '{"Table":{"CatalogId":"<account>:s3tablescatalog/<bucket>","DatabaseName":"pharma_lakehouse","Name":"manufacturing_batches"}}' \
  --permissions SELECT DESCRIBE
```

This ensures clinical data is not accessible to manufacturing teams and vice versa, enforcing domain-level data governance.

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.

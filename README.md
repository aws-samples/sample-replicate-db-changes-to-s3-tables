# Real-Time CDC from Amazon Aurora to Amazon S3 Tables using AWS DMS

## Overview
Organizations running transactional workloads on Amazon Aurora increasingly need to make operational data available for analytics without impacting production performance. Traditional approaches—such as ETL pipelines or batch exports—introduce latency, operational overhead, and require significant custom code. For teams building modern data lakes on Apache Iceberg, the challenge is even greater: CDC pipelines must correctly handle INSERT, UPDATE, and DELETE operations, provide ACID properties, and manage schema evolution without data gaps.

Until recently, achieving this required continuously running custom Spark streaming jobs on AWS Glue or Amazon EMR, leading to high compute costs and ongoing engineering effort. Amazon Data Firehose now supports Apache Iceberg as a native destination, eliminating the need for custom code.

In this post, we present a fully managed, near real-time CDC pipeline that streams changes from multiple Amazon Aurora PostgreSQL-Compatible Edition (Aurora PostgreSQL) or MySQL clusters into Apache Iceberg tables in Amazon S3 using AWS Database Migration Service (AWS DMS), Amazon Kinesis Data Streams, AWS Lambda, and Amazon Data Firehose—enabling scalable, cross-domain analytics with minimal operational burden.

### CDC Pipeline

![Architecture Diagram](aurora-cdc-s3tables-architecture.png)

## Architecture

The pipeline consists of six components working together:

Amazon Aurora PostgreSQL-Compatible Edition (Aurora PostgreSQL) — Source databases for different business domains (for example, Clinical Operations and Manufacturing). Logical replication is enabled, allowing AWS DMS to read the PostgreSQL Write-Ahead Log (WAL) and capture row-level changes without impacting transactional workloads.

AWS Database Migration Service (AWS DMS) — Dedicated replication instances ingest CDC events from each Aurora cluster and publish them to a central streaming layer. DMS securely retrieves database credentials from AWS Secrets Manager and enables reliable change capture.

Amazon Kinesis Data Streams — A shared ingestion stream that receives CDC events from all DMS tasks. It acts as a durable, ordered buffer, decoupling upstream change capture from downstream processing while preserving event sequencing.

AWS Lambda (Transformation Layer) — Invoked by Amazon Data Firehose to process incoming records. It transforms DMS CDC events into Apache Iceberg-compatible format by extracting payloads, mapping operation types (insert, update, delete), filtering control records, and enriching each record with routing metadata.

Amazon Data Firehose — Fully managed delivery service that consumes data from Kinesis Data Streams, applies Lambda-based transformations, and writes records into Apache Iceberg tables. It also handles failed record delivery to an S3 backup bucket for durability and troubleshooting.

Access Governance (AWS Lake Formation + AWS Glue Data Catalog) — Provides centralized governance and metadata management. Lake Formation enforces fine-grained access control, while the Glue Data Catalog maintains table definitions and schema metadata for the Iceberg tables.

Amazon S3 Tables (Apache Iceberg) with Amazon Athena — The storage and analytics layer. Data is written into Iceberg tables within a unified namespace (for example, pharma_lakehouse), supporting ACID transactions, schema evolution, and row-level operations. Amazon Athena enables direct querying for cross-domain analytics.

## Deployment

### Prerequisites

- Aurora PostgreSQL clusters with `rds.logical_replication = 1` enabled
- The `dms-vpc-role` IAM role for AWS DMS VPC management
- AWS Cloud Development Kit (AWS CDK) v2, Node.js 18+, AWS Command Line Interface (AWS CLI) v2

### Step 1: Create Aurora databases and tables

Run `scripts/0-setup-aurora-tables.sql`

### Step 2: Configure and deploy

Create a Secrets Manager secret for each Aurora source database:

```bash
aws secretsmanager create-secret \
  --name aurora-cdc-clinical-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-cluster-endpoint>","port":5432,"dbname":"clinical_db"}'
aws secretsmanager create-secret \
  --name aurora-cdc-manufacturing-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-cluster-endpoint>","port":5432,"dbname":"manufacturing_db"}'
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
  ],

  s3TablesBucketName: '<your-table-bucket-name>',
  s3TablesNamespace: 'pharma_lakehouse',
  // ... remaining config
};


```bash
# Update cdk/lib/v2/config.ts with your environment values
cd cdk
npm install
npx cdk --app "npx ts-node bin/app-v2.ts" deploy --all
```

This deploys 6 stacks in dependency order:

| Stack | Resources |
|-------|-----------|
| `CdcKinesisStream` | Kinesis Data Stream (shared by all DMS tasks) |
| `CdcDms` | DMS replication instances, Aurora source endpoints (with Secrets Manager), Kinesis target endpoint, replication tasks, IAM roles, security groups, VPC endpoint ingress rules |
| `CdcS3Tables` | S3 table bucket, namespace, 4 Iceberg tables with schemas |
| `CdcLambdaTransform` | Lambda function for DMS CDC event transformation and routing |
| `CdcFirehoseRole` | Firehose IAM role with Kinesis, S3 Tables, Glue, Lake Formation permissions |
| `CdcFirehose` | Firehose delivery stream (Kinesis source → Lambda transform → Iceberg destination), backup S3 bucket |

All resources are tagged with `CostCenter: cdc-s3tables-poc` for cost allocation tracking.

### Step 3: Post-deployment

```bash
# Grant Lake Formation permissions to Firehose role
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh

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
    "schema-name": "public",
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
npx cdk --app "npx ts-node bin/app-v2.ts" destroy --all

# Delete Secrets Manager secrets (if created manually)
aws secretsmanager delete-secret --secret-id aurora-cdc-clinical-db-credentials --force-delete-without-recovery
aws secretsmanager delete-secret --secret-id aurora-cdc-manufacturing-db-credentials --force-delete-without-recovery
```

## Security

- Aurora credentials are stored in AWS Secrets Manager — DMS is configured to read them via `PostgreSqlSettings` with a dedicated IAM role scoped to only the required secrets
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

// Aurora PostgreSQL
dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(5432), 'Aurora PostgreSQL');

// VPC endpoints for Kinesis and Secrets Manager (HTTPS)
dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(443), 'HTTPS to VPC endpoints');
```

> **Caution:** If any required port or destination is missed, DMS tasks will fail silently. Validate connectivity with `aws dms test-connection` after applying egress restrictions.

### 2. Secrets Manager Automatic Rotation

Enable automatic rotation of Aurora database credentials. This requires a rotation Lambda function and Aurora configuration:

```bash
aws secretsmanager rotate-secret \
  --secret-id aurora-cdc-clinical-db-credentials \
  --rotation-lambda-arn <rotation-lambda-arn> \
  --rotation-rules AutomaticallyAfterDays=30
```

See [Rotating AWS Secrets Manager secrets](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotating-secrets.html) for setup details. Ensure the rotation Lambda has network access to the Aurora cluster and that DMS tasks handle credential refresh gracefully.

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

### 4. Architecture Diagram Updates

For production documentation, the architecture diagram should include:
- VPC endpoints for Amazon Kinesis Data Streams and AWS Secrets Manager, shown outside the VPC boundary with PrivateLink connections
- Amazon CloudWatch for centralized logging from AWS Lambda, Amazon Data Firehose, and AWS DMS
- Standard AWS service naming throughout

### 5. IAM Policy Wildcards

The Firehose IAM role uses scoped wildcards for Glue Data Catalog and Lake Formation resources. These are required because:
- `glue:GetTable` on `table/*/*` — Firehose resolves Iceberg table metadata dynamically across the S3 Tables federated catalog
- `lakeformation:GetDataAccess` on `*` — this is an AWS API requirement; the action does not support resource-level permissions

In production, consider using [IAM Access Analyzer](https://docs.aws.amazon.com/IAM/latest/UserGuide/what-is-access-analyzer.html) to validate that effective permissions match intended access patterns.

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.

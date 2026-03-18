# Real-Time CDC from Amazon Aurora to Amazon S3 Tables using AWS DMS

## Overview

This solution builds a near real-time change data capture (CDC) pipeline that streams data from multiple Amazon Aurora PostgreSQL clusters into Apache Iceberg tables in Amazon S3 Tables using AWS DMS, Amazon Kinesis Data Streams, AWS Lambda, and Amazon Data Firehose. It enables cross-domain analytics across isolated Aurora clusters — such as joining clinical trial enrollment with manufacturing batch inventory — without impacting transactional workloads or requiring federated queries.

### CDC Pipeline

![Architecture Diagram](aurora-cdc-s3tables-architecture.png)

## Architecture

The pipeline consists of six components working together:

1. **Aurora PostgreSQL** — Source databases with logical replication enabled. Each Aurora cluster serves a different line of business. DMS reads the PostgreSQL WAL (Write-Ahead Log) to capture row-level changes without impacting database performance.

2. **AWS DMS** — Managed replication service that reads the PostgreSQL replication stream and publishes CDC events to a Kinesis Data Stream. One DMS replication instance and task is created per Aurora source. DMS authenticates to Aurora using credentials stored in AWS Secrets Manager.

3. **Amazon Kinesis Data Streams** — A shared stream that receives CDC events from all DMS tasks. Acts as a durable, ordered buffer between DMS and Firehose. Each record includes DMS metadata identifying the source schema and table.

4. **AWS Lambda** — Transform function that converts DMS CDC events into Iceberg-compatible records. It extracts the `data` payload, maps DMS operation types (`load`/`insert`/`update`/`delete`), drops control records, and sets `otfMetadata` routing to direct each record to the correct destination table.

5. **Amazon Data Firehose** — Delivery stream with Kinesis as source and Apache Iceberg Tables as destination. Invokes the Lambda function for record transformation and writes to the correct Iceberg table based on the routing metadata.

6. **Amazon S3 Tables** — Managed Apache Iceberg tables organized in a namespace (`pharma_lakehouse`). Supports row-level operations (insert, update, delete) with automatic compaction and snapshot management. AWS Lake Formation provides centralized governance and access control.

## Deployment

### Prerequisites

- An existing VPC with at least 2 subnets, VPC endpoints for Kinesis and Secrets Manager
- Aurora PostgreSQL clusters with `rds.logical_replication = 1` enabled
- Secrets Manager secrets for each Aurora source (containing `username`, `password`, `host`, `port`, `dbname`)
- The `dms-vpc-role` IAM role for DMS VPC management
- AWS CDK v2, Node.js 18+, AWS CLI v2

### Step 1: Create Aurora databases and tables

Run `scripts/0-setup-aurora-tables.sql` via the RDS Query Editor v2 on each Aurora cluster.

### Step 2: Configure and deploy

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

- Aurora credentials are stored in AWS Secrets Manager — DMS reads them via `PostgreSqlSettings` with a dedicated IAM role scoped to only the required secrets
- No plaintext passwords in CDK templates or CloudFormation outputs
- DMS replication instances run in private subnets with no public access
- DMS accesses Kinesis and Secrets Manager through VPC endpoints (no internet access required)
- All IAM roles follow least-privilege principles
- S3 Tables access is controlled through Lake Formation permissions
- Firehose backup bucket enforces SSL and has server access logging enabled
- All resources are tagged with a cost allocation tag for governance
- Kinesis Data Streams provides encryption at rest by default

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.

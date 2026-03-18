# Real-Time CDC from Amazon Aurora to Amazon S3 Tables using AWS DMS

## Overview

Organizations running transactional workloads on Amazon Aurora PostgreSQL often need to make operational data available for analytics without impacting production performance. This becomes especially challenging when data is distributed across multiple Aurora clusters — each owned by a different line of business — making it difficult to join datasets and build cross-domain analytics workflows.

Lakehouse architectures built on Apache Iceberg address these challenges by providing a unified data layer with ACID transactions, schema evolution, and time travel capabilities. Amazon S3 Tables provides native support for Apache Iceberg with automatic snapshot management and compaction, making it an ideal foundation for a governed lakehouse architecture.

However, organizations still need a reliable way to continuously ingest operational database changes into the lakehouse while preserving transactional performance.

This solution demonstrates how to build a near real-time change data capture (CDC) pipeline that streams data from **multiple Amazon Aurora PostgreSQL clusters** into Apache Iceberg tables in Amazon S3 Tables using **AWS DMS**, **Amazon Kinesis Data Streams**, **AWS Lambda**, and **Amazon Data Firehose**. This architecture enables scalable cross-domain analytics and lakehouse adoption while keeping transactional workloads isolated from analytics processing.

### Business Scenario

The solution models a pharmaceutical research organization with two separate Aurora clusters:

- **Clinical Operations Cluster** — Manages clinical trial protocols and subject enrollment data (`clinical_trials`, `trial_subjects`)
- **Manufacturing & Supply Chain Cluster** — Manages drug product catalog and batch production data (`drug_products`, `manufacturing_batches`)

These clusters are owned by different teams and cannot be queried together using standard SQL. The CDC pipeline unifies their data in S3 Tables, enabling cross-domain analytics such as correlating clinical trial enrollment with drug supply readiness — a query that would be extremely difficult with federated queries across separate Aurora clusters.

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

## Data Flow

### Stage 1: Aurora PostgreSQL → AWS DMS

```
Aurora PostgreSQL (Clinical)        ──► DMS Replication Instance ──► Kinesis Data Stream
   (port 5432)                              (VPC ENIs)
Aurora PostgreSQL (Manufacturing)   ──► DMS Replication Instance ──►       ↓
   (port 5432)                              (VPC ENIs)
```

DMS replication instances run inside your VPC and connect to each Aurora cluster on port 5432. DMS uses PostgreSQL's native logical replication to stream WAL changes. Each Aurora source has its own DMS replication task configured for `full-load-and-cdc` migration, which performs an initial bulk load of existing data followed by continuous CDC.

Key characteristics:
- **Zero impact on query performance** — DMS reads from the WAL, not from the tables themselves.
- **No triggers or application changes** — CDC is handled entirely at the database replication layer.
- **Guaranteed ordering** — Changes arrive in the exact order they were committed to the database.
- **Secrets Manager integration** — DMS reads Aurora credentials from Secrets Manager via `PostgreSqlSettings`, with a dedicated IAM role scoped to only the required secrets. No plaintext passwords in the CDK template.

### Stage 2: DMS → Kinesis Data Streams

DMS publishes each CDC event as a JSON record to the Kinesis Data Stream. The DMS Kinesis target endpoint is configured with `JSON_UNFORMATTED` message format and `includeNullAndEmpty: true` to preserve all column values.

Each record contains two sections:
- `data` — The actual row values (column key-value pairs)
- `metadata` — DMS metadata including `operation` (`load`, `insert`, `update`, `delete`), `schema-name`, `table-name`, and `timestamp`

### Stage 3: Kinesis → Firehose → Lambda Transform

Firehose continuously reads from the Kinesis Data Stream and invokes the Lambda function synchronously for each batch of records. The function performs three operations:

1. **Filter** — Drops control records (`record-type: control`) such as `create-table` events.
2. **Extract** — Pulls the `data` payload and maps the DMS operation (`load`/`insert` → `insert`, `update` → `update`, `delete` → `delete`).
3. **Route** — Sets the `otfMetadata` block with `destinationTableName` (from `metadata.table-name`) and `operation` to direct each record to the correct Iceberg table.

### Stage 4: Firehose → Amazon S3 Tables (Iceberg)

Firehose reads the `otfMetadata` from each transformed record and routes it to the correct Iceberg table in S3 Tables. Using the `uniqueKeys` configuration (e.g., `trial_id` for clinical_trials, `batch_id` for manufacturing_batches), Firehose performs the appropriate row-level operation:

| Operation | Behavior |
|-----------|----------|
| `insert` | Appends a new row to the Iceberg table |
| `update` | Matches the existing row by unique key and replaces it |
| `delete` | Matches the existing row by unique key and removes it |

### End-to-End Latency

Under typical conditions, a change committed in Aurora appears in the Iceberg table within **60–90 seconds**:

| Stage | Typical Latency |
|-------|----------------|
| Aurora WAL → DMS | < 1 second |
| DMS → Kinesis | < 1 second |
| Kinesis → Firehose pickup | 1–5 seconds |
| Firehose buffering | Up to 60 seconds (configurable) |
| Firehose → S3 Tables write | 1–5 seconds |

## Prerequisites

- An AWS account with permissions to create the resources listed below
- An existing VPC with at least 2 subnets in different Availability Zones
- **VPC endpoints** for Kinesis Data Streams and Secrets Manager in the same VPC (required for DMS in private subnets)
- One or more Aurora PostgreSQL clusters in the same VPC with logical replication enabled (`rds.logical_replication = 1`)
- A Secrets Manager secret per Aurora source database containing `{"username": "...", "password": "...", "host": "...", "port": 5432, "dbname": "..."}`
- The `dms-vpc-role` IAM role (DMS service-linked role for VPC access)
- AWS CDK v2 installed (`npm install -g aws-cdk`)
- Node.js 18+ and npm
- AWS CLI v2 configured with appropriate credentials

### DMS VPC Role

DMS requires a service-linked role named `dms-vpc-role` to manage VPC resources. Create it if it doesn't exist:

```bash
aws iam create-role --role-name dms-vpc-role \
  --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"dms.amazonaws.com"},"Action":"sts:AssumeRole"}]}'

aws iam attach-role-policy --role-name dms-vpc-role \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonDMSVPCManagementRole
```

### VPC Endpoints

DMS replication instances run in private subnets and need VPC endpoints to reach Kinesis and Secrets Manager. Create them if they don't exist:

```bash
# Kinesis Data Streams VPC endpoint
aws ec2 create-vpc-endpoint \
  --vpc-id <your-vpc-id> \
  --service-name com.amazonaws.<region>.kinesis-streams \
  --vpc-endpoint-type Interface \
  --subnet-ids <subnet-1> <subnet-2> \
  --security-group-ids <kinesis-vpce-sg-id>

# Secrets Manager VPC endpoint
aws ec2 create-vpc-endpoint \
  --vpc-id <your-vpc-id> \
  --service-name com.amazonaws.<region>.secretsmanager \
  --vpc-endpoint-type Interface \
  --subnet-ids <subnet-1> <subnet-2> \
  --security-group-ids <secretsmanager-vpce-sg-id>
```

Note the security group IDs of each VPC endpoint — you'll need them in `config.ts`. The CDK stack automatically adds ingress rules allowing the DMS security group to reach these endpoints on port 443.

### Secrets Manager Setup

Create a Secrets Manager secret for each Aurora source database:

```bash
aws secretsmanager create-secret \
  --name aurora-cdc-clinical-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-cluster-endpoint>","port":5432,"dbname":"clinical_db"}'

aws secretsmanager create-secret \
  --name aurora-cdc-manufacturing-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-cluster-endpoint>","port":5432,"dbname":"manufacturing_db"}'
```

### Aurora PostgreSQL Setup

Connect to each Aurora cluster using the **RDS Query Editor v2** (AWS Console → RDS → Query Editor v2) and run the SQL from `scripts/0-setup-aurora-tables.sql`.

**Step 1** — Connect to `postgres` database on each cluster and create the application databases:

```sql
CREATE DATABASE clinical_db;
CREATE DATABASE manufacturing_db;
```

**Step 2** — Connect to `clinical_db` and create the clinical tables:

```sql
CREATE TABLE IF NOT EXISTS public.clinical_trials (
    trial_id VARCHAR(50) PRIMARY KEY, trial_name VARCHAR(255), drug_product_id VARCHAR(50),
    phase VARCHAR(20), status VARCHAR(50), therapeutic_area VARCHAR(100),
    principal_investigator VARCHAR(255), site_count INTEGER, target_enrollment INTEGER,
    start_date VARCHAR(50), estimated_end_date VARCHAR(50), updated_at TIMESTAMP DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.trial_subjects (
    subject_id VARCHAR(50) PRIMARY KEY, trial_id VARCHAR(50), enrollment_date VARCHAR(50),
    status VARCHAR(50), cohort VARCHAR(50), site_id VARCHAR(50),
    adverse_event_count INTEGER DEFAULT 0, last_visit_date VARCHAR(50), updated_at TIMESTAMP DEFAULT NOW()
);

ALTER TABLE public.clinical_trials REPLICA IDENTITY FULL;
ALTER TABLE public.trial_subjects REPLICA IDENTITY FULL;
```

**Step 3** — Connect to `manufacturing_db` and create the manufacturing tables:

```sql
CREATE TABLE IF NOT EXISTS public.drug_products (
    product_id VARCHAR(50) PRIMARY KEY, product_name VARCHAR(255), product_line VARCHAR(100),
    category VARCHAR(50), therapeutic_area VARCHAR(100), formulation VARCHAR(50),
    regulatory_status VARCHAR(50), updated_at TIMESTAMP DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.manufacturing_batches (
    batch_id VARCHAR(50) PRIMARY KEY, product_id VARCHAR(50), facility VARCHAR(255),
    batch_size INTEGER, status VARCHAR(50), yield_pct DECIMAL(5,2),
    manufacture_date VARCHAR(50), expiry_date VARCHAR(50), available_units INTEGER,
    updated_at TIMESTAMP DEFAULT NOW()
);

ALTER TABLE public.drug_products REPLICA IDENTITY FULL;
ALTER TABLE public.manufacturing_batches REPLICA IDENTITY FULL;
```

> **Note:** `REPLICA IDENTITY FULL` is required for DMS to capture the complete before-image on updates and deletes.

## Deployment

### Step 1: Configure

Update `cdk/lib/v2/config.ts` with your environment values:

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
```

### Step 2: Deploy CDK stacks

```bash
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

> **Note:** DMS replication instances take ~10 minutes to create.

All resources are tagged with `CostCenter: cdc-s3tables-poc` for cost allocation tracking.

### Step 3: Grant Lake Formation permissions

After CDK deployment completes, run the Lake Formation grants script:

```bash
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh
```

This grants the Firehose role `ALL` permissions on the `pharma_lakehouse` database and all tables in the S3 Tables catalog. The caller must be a Lake Formation admin.

### Step 4: Test DMS endpoint connections and start tasks

DMS replication tasks are created in `ready` state. Before starting them, test the endpoint connections:

1. Open **AWS Console → DMS → Replication tasks**
2. Select each task → **Actions → Test connections** for both source and target endpoints
3. Verify all connections show `successful`
4. Select each task → **Actions → Start/Resume** to begin replication

Alternatively, use the CLI:

```bash
# Test connections (repeat for each replication instance + endpoint pair)
aws dms test-connection \
  --replication-instance-arn <replication-instance-arn> \
  --endpoint-arn <endpoint-arn>

# Check connection status
aws dms describe-connections --query "Connections[].{Endpoint:EndpointIdentifier,Status:Status}"

# Start tasks
aws dms start-replication-task \
  --replication-task-arn <task-arn> \
  --start-replication-task-type start-replication
```

Once started, DMS performs a full-load of existing data followed by continuous CDC. Monitor progress:

```bash
aws dms describe-replication-tasks \
  --query "ReplicationTasks[].{Id:ReplicationTaskIdentifier,Status:Status,FullLoad:ReplicationTaskStats.FullLoadProgressPercent,Tables:ReplicationTaskStats.TablesLoaded}"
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

## Testing

The `scripts/` directory contains SQL scripts for end-to-end testing. Run the Aurora scripts from the **RDS Query Editor v2** connected to the appropriate cluster, and the verification scripts from the **Amazon Athena** console.

### Case 1: Initial Data Load

**Step 1** — Insert test data into both Aurora clusters via the RDS Query Editor v2:

Run `scripts/1-insert-test-data.sql` — each section is clearly marked with the target cluster:
- Connect to **Clinical Operations Cluster** (`clinical_db`): 4 clinical trials + 7 trial subjects
- Connect to **Manufacturing & Supply Chain Cluster** (`manufacturing_db`): 4 drug products + 6 manufacturing batches

**Step 2** — Wait 60–90 seconds for CDC propagation, then verify in Athena:

Run `scripts/2-verify-s3tables-initial.sql` to verify row counts and data in all 4 tables.

Select the S3 Tables catalog (`s3tablescatalog/<your-table-bucket-name>`) and `pharma_lakehouse` database in the Athena Query Editor, then query each table:

**clinical_trials** — 4 rows (CT-001 through CT-004, with CT-003 in `recruiting` status):

![Initial clinical_trials](docs/01-initial-clinical-trials.png)

**drug_products** — 4 rows (PROD-001 through PROD-004):

![Initial drug_products](docs/02-initial-drug-products.png)

**manufacturing_batches** — 6 rows (BATCH-001 through BATCH-006):

![Initial manufacturing_batches](docs/03-initial-manufacturing-batches.png)

**trial_subjects** — 7 rows (SUB-001 through SUB-007, including SUB-005 and SUB-006 in `screening`):

![Initial trial_subjects](docs/04-initial-trial-subjects.png)

**Step 3** — Run the cross-domain join query that correlates clinical trial enrollment (from the Clinical cluster) with manufacturing batch inventory (from the Manufacturing cluster):

![Initial join query](docs/05-initial-join-query.png)

This query joins data from **both Aurora clusters** — something that would require federated queries across separate databases but is trivial once CDC unifies the data in S3 Tables.

**Initial join results** — 3 active trials with their drug supply readiness:

![Initial join results](docs/06-initial-join-results.png)

Note: CT-003 does not appear because its status is `recruiting` (filtered by `WHERE status = 'active'`).

### Case 2: Upsert and Delete Propagation

**Step 4** — Run upsert and delete operations via the RDS Query Editor v2 against both Aurora clusters:

Run `scripts/3-upsert-test-data.sql` which executes 9 operations across both clusters:
- Trial status change (CT-003: recruiting → active)
- Subject enrollment updates (SUB-006: screening → enrolled, SUB-002: adverse event count increased)
- New subject enrollments (SUB-008, SUB-009)
- Subject withdrawal / **delete** (SUB-005 removed from CT-002)
- Manufacturing batch QA release (BATCH-004: qa-review → released)
- Batch status change (BATCH-005: in-progress → qa-review)
- Emergency batch creation (BATCH-007)
- Inventory consumption (BATCH-001: 48000 → 43000 units)

**Step 5** — Wait 60–90 seconds, then run the same cross-domain join query in Athena:

![Upsert join query](docs/07-upsert-join-query.png)

**Updated join results** — now shows 4 active trials (CT-003 appeared) with all CDC changes reflected:

![Final join results](docs/10-final-join-results.png)

**Key changes visible in the join results (compared to initial query):**

1. **CT-003 now appears** — status changed from `recruiting` → `active`, with 2 enrolled subjects and 9,730 available units in QA review
2. **CT-001** — enrolled_subjects increased from 3 → 4, available_units decreased from 95,500 → 90,500
3. **CT-002** — enrolled_subjects decreased from 2 → 1 (SUB-005 **deleted**), available_units increased from 28,000 → 57,000, released_batches increased from 1 → 2
4. **CT-004** — in_progress_batches increased from 0 → 1 (emergency BATCH-007)

This demonstrates that **inserts**, **updates**, and **deletes** all flow correctly through the CDC pipeline from Aurora to S3 Tables, and the cross-domain join reflects changes from both clusters in near real-time.

## Project Structure

```
├── cdk/
│   ├── bin/app-v2.ts                          # CDK app entry point
│   └── lib/v2/
│       ├── config.ts                          # Shared configuration (all parameters)
│       ├── 1-kinesis-stream-stack.ts          # Kinesis Data Stream
│       ├── 2-dms-stack.ts                     # DMS replication instances, endpoints, tasks, VPC endpoint SG rules
│       ├── 3-s3-tables-stack.ts               # S3 table bucket, namespace, Iceberg tables
│       ├── 4-lambda-transform-stack.ts        # Lambda transform function
│       ├── 5-firehose-role-stack.ts           # Firehose IAM role
│       └── 7-firehose-stack.ts                # Firehose delivery stream + backup bucket
├── lambda/
│   └── firehose-dms-transform.py              # DMS CDC event transform + multi-table routing
├── scripts/
│   ├── 0-setup-aurora-tables.sql              # Create databases and tables on Aurora clusters
│   ├── 1-insert-test-data.sql                 # Case 1: Insert initial test data
│   ├── 2-verify-s3tables-initial.sql          # Verify initial load + cross-domain join (Athena)
│   ├── 3-upsert-test-data.sql                 # Case 2: Upsert operations
│   ├── 4-verify-upserts.sql                   # Verify upserts + updated join results (Athena)
│   └── setup-lakeformation-grants.sh          # Post-deployment Lake Formation grants
```

## Cost Considerations

Primary cost drivers for this pipeline (us-east-1 pricing):

| Component | Estimated Monthly Cost | Notes |
|-----------|----------------------|-------|
| DMS Replication Instances (2× dms.t3.medium) | ~$140 | One per Aurora source; can be stopped when not in use |
| Kinesis Data Streams (2 shards) | ~$30 | Shard-hour pricing + PUT payload units |
| Firehose Data Processing | Variable | Based on data volume ingested |
| S3 Tables | Variable | Storage + request costs |
| Lambda | Minimal | Only invoked during Firehose delivery |

All resources are tagged with `CostCenter: cdc-s3tables-poc` for cost tracking via AWS Cost Explorer.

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

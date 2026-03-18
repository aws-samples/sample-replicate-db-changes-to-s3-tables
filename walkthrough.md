## Walkthrough

The following steps walk you through building the CDC pipeline end to end. The solution uses **AWS CDK** to deploy the core pipeline infrastructure (Kinesis, DMS, S3 Tables, Lambda, Firehose). A few resources must be set up manually before and after the CDK deployment.

### What CDK deploys

| Resource | CDK Stack |
|----------|-----------|
| Kinesis Data Stream | `CdcKinesisStream` |
| DMS replication instances, source/target endpoints, replication tasks, IAM roles, security groups, VPC endpoint ingress rules | `CdcDms` |
| S3 table bucket, namespace, 4 Iceberg tables | `CdcS3Tables` |
| Lambda transform function | `CdcLambdaTransform` |
| Firehose IAM role | `CdcFirehoseRole` |
| Firehose delivery stream, backup S3 bucket with access logging | `CdcFirehose` |

### What you set up manually

| Resource | When | Why not CDK? |
|----------|------|-------------|
| Aurora cluster parameter group (`rds.logical_replication = 1`) | Before CDK | Cluster-level config, typically pre-existing |
| Aurora databases and tables | Before CDK | Application schema, run via RDS Query Editor v2 |
| `dms-vpc-role` IAM role | Before CDK | Account-level DMS prerequisite, created once |
| VPC endpoints (Kinesis, Secrets Manager) | Before CDK | Shared VPC resources, typically pre-existing |
| Secrets Manager secrets | Before CDK | Contains passwords, should not be in CDK templates |
| Lake Formation grants | After CDK | Limited CloudFormation support for S3 Tables catalog |
| DMS task start | After CDK | Tasks created in `ready` state for connection testing first |

### Prerequisites

Before you begin, ensure you have the following:

- An AWS account with permissions to create AWS DMS, Amazon Kinesis, Amazon Data Firehose, AWS Lambda, Amazon S3 Tables, AWS Lake Formation, and IAM resources.
- An existing VPC with at least two subnets in different Availability Zones.
- One or more Aurora PostgreSQL clusters in the same VPC with logical replication enabled.
- VPC endpoints for Kinesis Data Streams and Secrets Manager in the same VPC.
- The `dms-vpc-role` IAM role (DMS service-linked role for VPC access).
- AWS CDK v2 installed (`npm install -g aws-cdk`).
- Node.js 18+ and npm.
- AWS CLI v2 installed and configured with appropriate credentials.

### Step 1: Enable CDC in Aurora PostgreSQL

PostgreSQL supports change data capture (CDC) through its logical replication framework, which allows database changes to be streamed from the write-ahead log (WAL). AWS DMS uses this mechanism to continuously read row-level changes and publish them to a Kinesis Data Stream.

To enable logical replication in Amazon Aurora PostgreSQL, configure a custom DB cluster parameter group:

1. Create a custom parameter group and set the following parameter:

   ```
   rds.logical_replication = 1
   ```

2. Apply the parameter group to your Aurora cluster and reboot the cluster for the change to take effect. For more information, see [Logical replication for Aurora PostgreSQL](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraPostgreSQL.Replication.Logical.html).

3. Connect to your Aurora PostgreSQL cluster using the **RDS Query Editor v2** (AWS Console → RDS → Query Editor v2). First, connect to the `postgres` database and create the application databases:

```sql
CREATE DATABASE clinical_db;
CREATE DATABASE manufacturing_db;
```

4. Connect to `clinical_db` and create the clinical tables:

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

5. Connect to `manufacturing_db` and create the manufacturing tables:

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

> **Important:** `REPLICA IDENTITY FULL` is required for DMS to capture the complete before-image on updates and deletes. Without it, DMS cannot identify which row to update or delete in the target.

### Step 2: Configure DMS prerequisites

**IAM role for VPC management**

AWS DMS requires an IAM role named `dms-vpc-role` to manage network interfaces in your VPC. If you have previously used DMS in your account, this role already exists. Otherwise, create it using the IAM console or CLI. For more information, see [Creating the dms-vpc-role for database migration](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_DMS_migration-IAM.dms-vpc-role.html).

```bash
aws iam create-role --role-name dms-vpc-role \
  --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"dms.amazonaws.com"},"Action":"sts:AssumeRole"}]}'

aws iam attach-role-policy --role-name dms-vpc-role \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonDMSVPCManagementRole
```

**VPC endpoints for Kinesis and Secrets Manager**

Starting with AWS DMS version 3.4.7, replication instances in private subnets require VPC endpoints to communicate with AWS services. Without VPC endpoints, DMS cannot reach Kinesis Data Streams (to publish CDC events) or Secrets Manager (to retrieve database credentials) from a private subnet. VPC endpoints ensure all traffic remains within the VPC without traversing the public internet, providing consistent bandwidth and improved security. For more information, see [VPC endpoint considerations for AWS DMS](https://aws.amazon.com/blogs/database/vpc-endpoint-considerations-for-upgrading-or-creating-aws-dms-version-3-4-7-or-higher/).

Create the VPC endpoints if they don't exist:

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

Note the security group IDs of each VPC endpoint — you need them in `config.ts`. The CDK stack automatically adds ingress rules allowing the DMS security group to reach these endpoints on port 443.

### Step 3: Store database credentials in Secrets Manager

AWS DMS provides [integration with AWS Secrets Manager](https://aws.amazon.com/blogs/database/configure-an-aws-dms-endpoint-to-access-cross-account-secrets-from-aws-secrets-manager/) for storing database credentials. This integration allows you to store, rotate, and retrieve credentials used in DMS endpoints without embedding plaintext passwords in infrastructure templates. The CDK stack configures each DMS source endpoint with `PostgreSqlSettings.secretsManagerSecretId`, and creates a dedicated IAM role with the regional DMS service principal (`dms.<region>.amazonaws.com`) scoped to only the required secrets.

Create a Secrets Manager secret for each Aurora source database:

```bash
aws secretsmanager create-secret \
  --name aurora-cdc-clinical-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-cluster-endpoint>","port":5432,"dbname":"clinical_db"}'

aws secretsmanager create-secret \
  --name aurora-cdc-manufacturing-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-cluster-endpoint>","port":5432,"dbname":"manufacturing_db"}'
```

Note the secret ARNs — you need them in `config.ts`.

### Step 4: Configure CDK

Clone the repository and install dependencies:

```bash
git clone <repository-url>
cd cdk
npm install
```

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
```

Key configuration notes:

- **`kinesisVpceSecurityGroupId` / `secretsManagerVpceSecurityGroupId`** — The security groups attached to your VPC endpoints. The CDK adds ingress rules allowing the DMS security group to reach these endpoints on port 443.
- **`auroraSources`** — An array of Aurora source configurations. Each entry creates a separate DMS replication instance, source endpoint, and replication task. All tasks write to the same Kinesis stream.
- **`secretArn`** — The Secrets Manager secret containing the database credentials. DMS reads `username`, `password`, `host`, and `port` from the secret.
- **`tableKeys`** — The primary key column for each table. Firehose uses these to match incoming records against existing rows for update and delete operations in the Iceberg tables.
- **`s3TablesBucketName`** — The name for your S3 table bucket. Table bucket names must be globally unique across all AWS accounts.

### Step 5: Deploy the CDK stacks

Deploy all six stacks with a single command. CDK resolves the dependency order automatically and creates all the pipeline infrastructure — Kinesis stream, DMS replication instances with endpoints and tasks, S3 Tables with Iceberg schemas, Lambda transform, Firehose IAM role, and Firehose delivery stream with backup bucket:

```bash
npx cdk --app "npx ts-node bin/app-v2.ts" deploy --all
```

When prompted, review the IAM changes and confirm the deployment. The CDK deploys the following stacks:

| Stack | What CDK creates |
|-------|-----------------|
| `CdcKinesisStream` | Kinesis Data Stream (2 shards, 24-hour retention) — shared by all DMS tasks |
| `CdcDms` | **Per Aurora source:** DMS replication instance, Aurora source endpoint (with Secrets Manager integration), replication task (`full-load-and-cdc`). **Shared:** Kinesis target endpoint, DMS security group, IAM roles for Kinesis writes and Secrets Manager reads, ingress rules on Kinesis and Secrets Manager VPC endpoint security groups |
| `CdcS3Tables` | S3 table bucket, `pharma_lakehouse` namespace, 4 Iceberg tables (`clinical_trials`, `trial_subjects`, `drug_products`, `manufacturing_batches`) with full column schemas |
| `CdcLambdaTransform` | Lambda function (`firehose-dms-transform`) with scoped IAM role and CloudWatch log group. Converts DMS CDC format to flattened JSON, maps operation types, drops control records, sets `otfMetadata` routing |
| `CdcFirehoseRole` | Firehose IAM role with scoped permissions for Kinesis, S3 Tables, Glue Data Catalog (including S3 Tables sub-catalog), Lake Formation, Lambda invocation, S3 backup bucket, and CloudWatch logging |
| `CdcFirehose` | Firehose delivery stream (Kinesis source → Lambda transform → Iceberg destination) with 4 table configurations and unique keys for upsert/delete. S3 backup bucket with SSL enforcement and server access logging |

> **Note:** DMS replication instances take approximately 10 minutes to create. The total deployment time is approximately 15 minutes.

All resources are tagged with `CostCenter: cdc-s3tables-poc` for cost allocation tracking.

### Step 6: Grant Lake Formation permissions

After CDK deployment completes, run the Lake Formation grants script. This step is separate from CDK because the Lake Formation API for S3 Tables sub-catalogs has limited CloudFormation support:

```bash
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh
```

This grants the Firehose role `ALL` permissions on the `pharma_lakehouse` database and all tables in the S3 Tables catalog. The caller must be a Lake Formation admin.

### Step 7: Test DMS endpoint connections and start tasks

DMS replication tasks are created in `ready` state. Before starting them, test the endpoint connections to verify network connectivity between the replication instances and both the source (Aurora) and target (Kinesis) endpoints. As recommended in [AWS DMS implementation guide: Building resilient database migrations](https://aws.amazon.com/blogs/database/aws-dms-implementation-guide-building-resilient-database-migrations-through-testing-monitoring-and-sops/), running connection tests as part of a proof of concept helps discover and remediate environmental issues early. For DMS replication instances in private subnets with a Kinesis target, ensure VPC endpoint connectivity is established as described in [Tune replication performance with AWS DMS for an Amazon Kinesis Data Streams target endpoint](https://aws.amazon.com/blogs/database/tune-replication-performance-with-aws-dms-for-an-amazon-kinesis-data-streams-target-endpoint-part-3/).

```bash
# Test connections (repeat for each replication instance + endpoint pair)
aws dms test-connection \
  --replication-instance-arn <replication-instance-arn> \
  --endpoint-arn <endpoint-arn>

# Check connection status
aws dms describe-connections \
  --query "Connections[].{Endpoint:EndpointIdentifier,Status:Status}"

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

You should see both tasks in `running` status with `FullLoadProgressPercent: 100` and the correct number of tables loaded.

> **Note:** If connection tests fail, verify that the DMS security group has outbound access to the Aurora security group (port 5432) and the VPC endpoint security groups (port 443). The CDK stack creates these rules automatically, but pre-existing security group configurations may conflict.

### Step 8: Insert test data and verify initial load

With the pipeline running, insert test data into both Aurora clusters via the RDS Query Editor v2.

Run `scripts/1-insert-test-data.sql` — each section is clearly marked with the target cluster:
- Connect to **Clinical Operations Cluster** (`clinical_db`): 4 clinical trials + 7 trial subjects
- Connect to **Manufacturing & Supply Chain Cluster** (`manufacturing_db`): 4 drug products + 6 manufacturing batches

Wait 60–90 seconds for CDC propagation, then verify in Athena. Select the S3 Tables catalog (`s3tablescatalog/<your-table-bucket-name>`) and `pharma_lakehouse` database in the Athena Query Editor.

**clinical_trials** — 4 rows (CT-001 through CT-004, with CT-003 in `recruiting` status):

![Initial clinical_trials](docs/01-initial-clinical-trials.png)

**drug_products** — 4 rows (PROD-001 through PROD-004):

![Initial drug_products](docs/02-initial-drug-products.png)

**manufacturing_batches** — 6 rows (BATCH-001 through BATCH-006):

![Initial manufacturing_batches](docs/03-initial-manufacturing-batches.png)

**trial_subjects** — 7 rows (SUB-001 through SUB-007, including SUB-005 and SUB-006 in `screening`):

![Initial trial_subjects](docs/04-initial-trial-subjects.png)

Now run the cross-domain join query from `scripts/2-verify-s3tables-initial.sql`. This query joins data from **both Aurora clusters** — something that would require federated queries across separate databases but is trivial once CDC unifies the data in S3 Tables:

![Initial join query](docs/05-initial-join-query.png)

**Initial join results** — 3 active trials with their drug supply readiness:

![Initial join results](docs/06-initial-join-results.png)

Note: CT-003 does not appear because its status is `recruiting` (filtered by `WHERE status = 'active'`).

### Step 9: Test upsert and delete propagation

Run upsert and delete operations via the RDS Query Editor v2 against both Aurora clusters using `scripts/3-upsert-test-data.sql`. This executes 9 operations:

- Trial status change (CT-003: recruiting → active)
- Subject enrollment updates (SUB-006: screening → enrolled, SUB-002: adverse event count increased)
- New subject enrollments (SUB-008, SUB-009)
- Subject withdrawal / **delete** (SUB-005 removed from CT-002)
- Manufacturing batch QA release (BATCH-004: qa-review → released)
- Batch status change (BATCH-005: in-progress → qa-review)
- Emergency batch creation (BATCH-007)
- Inventory consumption (BATCH-001: 48000 → 43000 units)

Wait 60–90 seconds, then run the same cross-domain join query in Athena:

![Upsert join query](docs/07-upsert-join-query.png)

**Updated join results** — now shows 4 active trials (CT-003 appeared) with all CDC changes reflected:

![Final join results](docs/10-final-join-results.png)

**Key changes visible in the join results (compared to initial query):**

1. **CT-003 now appears** — status changed from `recruiting` → `active`, with 2 enrolled subjects and 9,730 available units in QA review
2. **CT-001** — enrolled_subjects increased from 3 → 4, available_units decreased from 95,500 → 90,500
3. **CT-002** — enrolled_subjects decreased from 2 → 1 (SUB-005 **deleted**), available_units increased from 28,000 → 57,000, released_batches increased from 1 → 2
4. **CT-004** — in_progress_batches increased from 0 → 1 (emergency BATCH-007)

This demonstrates that **inserts**, **updates**, and **deletes** all flow correctly through the CDC pipeline from Aurora to S3 Tables, and the cross-domain join reflects changes from both clusters in near real-time.

## Cleaning up

To avoid ongoing charges, delete the resources in reverse dependency order. DMS replication instances (~$70/month each) are the largest cost driver.

Delete the CDK stacks:

```bash
cd cdk
npx cdk --app "npx ts-node bin/app-v2.ts" destroy --all
```

When prompted, confirm the deletion of each stack. The stacks are deleted in reverse dependency order automatically.

Delete the Secrets Manager secrets that were created manually:

```bash
aws secretsmanager delete-secret --secret-id aurora-cdc-clinical-db-credentials --force-delete-without-recovery
aws secretsmanager delete-secret --secret-id aurora-cdc-manufacturing-db-credentials --force-delete-without-recovery
```

Optionally, clean up the DMS VPC role if no longer needed:

```bash
aws iam detach-role-policy --role-name dms-vpc-role \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonDMSVPCManagementRole
aws iam delete-role --role-name dms-vpc-role
```

> **Note:** The DMS VPC role is shared across all DMS deployments in the account. Only delete it if you have no other DMS resources.

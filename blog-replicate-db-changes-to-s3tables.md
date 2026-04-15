AWS Big Data Blog

March 2026  ·  Authors: TBD

# Replicate database changes to Amazon S3 Tables using AWS DMS, Amazon Kinesis Data Streams, and Amazon Data Firehose

Organizations running transactional workloads on relational databases increasingly need to make operational data available for analytics without impacting production performance. Traditional approaches-such as ETL pipelines or batch exports-introduce operational overhead, latency, and often require thousands of lines of custom code to maintain. For teams building modern data lakes on [Apache Iceberg](https://docs.aws.amazon.com/prescriptive-guidance/latest/apache-iceberg-on-aws/what-is-iceberg.html), every change data capture (CDC) pipeline must correctly handle INSERT, UPDATE, and DELETE operations, preserve ACID semantics, and manage schema evolution-all without gaps in the change stream.

For some database engines, [Amazon Zero-ETL integrations](https://docs.aws.amazon.com/prescriptive-guidance/latest/strategy-migration/zero-etl.html) provide a native, fully managed path to replicate data into analytics destinations. Where a Zero-ETL integration is available for your source and target combination, it should be the preferred approach. However, many common enterprise sources-including [Amazon RDS for Oracle](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Oracle.html), [Amazon RDS for SQL Server](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_SQLServer.html), self-managed databases, and heterogeneous environments-do not yet have a native Zero-ETL path. Additionally, there is currently no native Zero-ETL integration into [Amazon S3 Tables](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables.html) (managed Apache Iceberg). For these sources and targets, a generalized CDC ingestion pattern is needed.

This challenge is amplified in enterprises that operate dozens of database clusters across product lines and business domains. When data is distributed across separate clusters-for example, clinical operations on one cluster and manufacturing on another-building a single analytical data product requires identifying which clusters hold the relevant data, constructing cross-database ETL pipelines, and aggregating results. A clinical trial manager who needs to correlate enrollment data with drug supply availability must pull from two clusters owned by two different teams, a process that can take weeks per data product. [Amazon Athena](https://docs.aws.amazon.com/athena/latest/ug/what-is.html) federated queries can join across data sources for simple lookups, but they do not perform well for cross-database joins at analytical scale. Moving the data into a unified lakehouse eliminates these constraints: analysts can discover, join, and query data from all business domains in a single catalog, and a CDC pipeline makes that data available within seconds of the operational change.

[Amazon Data Firehose](https://docs.aws.amazon.com/firehose/latest/dev/what-is-this-service.html) now supports Amazon S3 Tables (managed Apache Iceberg) as a native destination, handling the Iceberg write path-Parquet conversion, manifest management, and atomic snapshot commits-without custom Spark or Glue streaming jobs. Amazon S3 Tables provides built-in [automated table optimization](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables.html) including compaction, snapshot management, and unreferenced file removal, so teams do not need to manage Iceberg table maintenance separately.

In this post, we show you how to build a generalized CDC pipeline that continuously replicates row-level changes from relational databases into Apache Iceberg tables in Amazon S3 Tables using [AWS Database Migration Service](https://docs.aws.amazon.com/dms/latest/userguide/Welcome.html) (AWS DMS), [Amazon Kinesis Data Streams](https://docs.aws.amazon.com/streams/latest/dev/introduction.html), [AWS Lambda](https://docs.aws.amazon.com/lambda/latest/dg/welcome.html), and Amazon Data Firehose. The walkthrough uses [Amazon Aurora PostgreSQL-Compatible Edition](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/Aurora.AuroraPostgreSQL.html) (Aurora PostgreSQL) for illustration, but the architecture is source-agnostic-AWS DMS supports [a wide range of source engines](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Introduction.Sources.html) including Amazon RDS for Oracle, Amazon RDS for SQL Server, Amazon RDS for MySQL, and self-managed databases. The CDK components are modular and reusable across any DMS-supported source. We include a reusable Lambda transformation function that routes CDC events from multiple source tables through a single Firehose delivery stream, reducing infrastructure cost and operational complexity.

## Solution overview

The following diagram illustrates the solution architecture.

![Architecture Diagram](aurora-cdc-s3tables-architecture.png)

*Figure 1. End-to-end CDC pipeline from Amazon Aurora to Apache Iceberg tables in Amazon S3 Tables.*

The data flow works as follows:

1. Aurora PostgreSQL captures row-level database changes (insert, update, and delete) using [PostgreSQL logical replication](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html#CHAP_Source.PostgreSQL.CDC).
2. AWS DMS reads the PostgreSQL replication stream and publishes CDC events to a shared [Amazon Kinesis data stream](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html). Each Aurora source has a dedicated DMS replication instance (`dms.t3.medium`) running in `full-load-and-cdc` [migration mode](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Task.CDC.html)-performing an initial bulk load followed by continuous CDC. DMS securely retrieves database credentials from [AWS Secrets Manager](https://docs.aws.amazon.com/secretsmanager/latest/userguide/intro.html) via [`PostgreSqlSettings`](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html).
3. Amazon Data Firehose consumes records from the Kinesis data stream and invokes an AWS Lambda function to transform DMS CDC events into Iceberg-compatible records.
4. The Lambda function enriches records with routing metadata that indicates the destination table and the operation type (insert, update, or delete).
5. Amazon Data Firehose writes the transformed records to Apache Iceberg tables in [Amazon S3 Tables](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables.html). S3 Tables handles automatic compaction and snapshot management.
6. [AWS Lake Formation](https://docs.aws.amazon.com/lake-formation/latest/dg/what-is-lake-formation.html) provides centralized governance and access control, while the [AWS Glue Data Catalog](https://docs.aws.amazon.com/glue/latest/dg/catalog-and-crawler.html) maintains table definitions and schema metadata.
7. Downstream analytics tools such as Amazon Athena, [Amazon Redshift](https://docs.aws.amazon.com/redshift/latest/dg/welcome.html), or [Amazon SageMaker Unified Studio](https://docs.aws.amazon.com/sagemaker/latest/dg/studio-updated.html) can query the unified data across all business domains.

## Architecture deep dive

### DMS CDC event format and operation mapping

AWS DMS captures every row-level change from Aurora PostgreSQL's Write-Ahead Log (WAL) using [logical replication](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html#CHAP_Source.PostgreSQL.CDC) and publishes it to Kinesis Data Streams as a structured JSON record. Each record contains a `data` object with the full after-image of the row and a `metadata` object with operation context:

```json
{
  "data": {
    "trial_id": "CT-001",
    "trial_name": "MONARCH-3 Phase III",
    "status": "active",
    "therapeutic_area": "oncology"
  },
  "metadata": {
    "timestamp": "2026-03-18T06:30:00.000000Z",
    "record-type": "data",
    "operation": "update",
    "schema-name": "public",
    "table-name": "clinical_trials"
  }
}
```

The `metadata.operation` field carries the CDC operation type. Firehose maps these to Iceberg operations using the `UniqueKeys` configuration-the primary key columns you specify when creating the delivery stream-to locate the matching row:

| DMS Operation | Meaning | Firehose Behavior |
|---------------|---------|-------------------|
| `load` | Full-load (initial snapshot) | INSERT |
| `insert` | New row | INSERT |
| `update` | Row modified | MERGE by primary key → UPDATE |
| `delete` | Row removed | MERGE by primary key → DELETE |

Control records (`record-type: control`) such as `create-table` events are filtered out by the Lambda function before reaching Firehose.

### Lambda multi-table routing: one stream, many tables

Without the Lambda routing layer, each Iceberg destination table would require its own Firehose delivery stream. For an enterprise with dozens of source tables, this creates infrastructure sprawl and unnecessary cost.

The solution includes a reusable Lambda function that solves this by routing CDC events from all source tables through a single Firehose delivery stream. For each record, the function:

1. **Filters** - Drops control records that are not data changes.
2. **Maps** - Translates DMS operation codes (`load`/`insert`/`update`/`delete`) to Firehose Iceberg operations.
3. **Routes** - Extracts the source table name from `metadata.table-name` and sets the `otfMetadata` block, which tells Firehose which Iceberg table to write to:

```json
{
  "metadata": {
    "otfMetadata": {
      "destinationDatabaseName": "pharma_lakehouse",
      "destinationTableName": "clinical_trials",
      "operation": "update"
    }
  }
}
```

This pattern means adding a new source table requires only a configuration change (adding the table to the DMS task and the Firehose `DestinationTableConfigurationList`)-no new infrastructure, no additional Firehose streams, and no code changes to the Lambda function.

### Amazon Kinesis Data Streams as a buffering layer

The Kinesis data stream sits between DMS and Firehose, serving as a durable, ordered buffer that decouples change capture from downstream processing. All DMS replication tasks publish to the same stream, which provides several operational benefits:

- **Ordering guarantees** - Changes to a given row are always processed in the order committed in Aurora. DMS uses the source table's primary key as the Kinesis [partition key](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html), so all changes to a specific row land on the same shard and are delivered in order.
- **Replay capability** - The stream retains records for 24 hours by default (configurable up to 365 days via the [retention period](https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html) setting), allowing Firehose to restart from a checkpoint without data loss.
- **Encryption at rest** - The stream uses [server-side encryption](https://docs.aws.amazon.com/streams/latest/dev/server-side-encryption.html) with AWS managed keys, protecting CDC data containing sensitive business information.
- **Independent scaling** - Shard capacity can be adjusted without affecting the upstream DMS tasks or downstream Firehose delivery.

### Amazon Data Firehose Iceberg destination

Firehose's native [Iceberg destination](https://docs.aws.amazon.com/firehose/latest/dev/apache-iceberg-prereq.html) is the central component in this architecture. When you configure a delivery stream with `IcebergDestinationConfiguration`, Firehose manages the complete Iceberg write path automatically:

1. Reads records from the Kinesis data stream
2. Invokes the Lambda transformation function for CDC event processing and routing
3. Buffers transformed records until the size or time threshold is reached
4. Converts buffered records to [Apache Parquet](https://docs.aws.amazon.com/athena/latest/ug/parquet-serde.html) columnar format
5. Writes Parquet data files to the S3 storage managed by Amazon S3 Tables
6. Updates Iceberg manifest files and commits the snapshot atomically by updating the `metadata_location` pointer in the [AWS Glue Data Catalog](https://docs.aws.amazon.com/glue/latest/dg/catalog-and-crawler.html)
7. Delivers any failed records to a separate S3 backup prefix for troubleshooting

The following table summarizes the key configuration parameters:

| Parameter | Value | Notes |
|-----------|-------|-------|
| `BufferingHints.SizeInMBs` | 1 | Triggers flush when buffer reaches this size |
| `BufferingHints.IntervalInSeconds` | 60 | Triggers flush after 60 seconds regardless of size |
| `UniqueKeys` | Primary key column(s) | Required for correct MERGE behavior on updates and deletes |
| `S3BackupMode` | `FailedDataOnly` | Only records that fail delivery are sent to the backup bucket |

Firehose flushes when either the size or the interval threshold is met, whichever occurs first. Note that `BufferingHints` are treated as hints, and Firehose might choose different values when it is optimal. With the buffering configuration used in this solution (1 MiB / 60 seconds), changes committed in Aurora typically appear in the Iceberg table within one to two minutes, depending on data volume and Firehose processing time. Amazon S3 Tables handles small file optimization automatically through its built-in [compaction](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables.html) process, which merges small files in the background without user intervention.
## Prerequisites

To follow along, you need the following:

- An AWS account with access to the services listed in this post
- [Aurora PostgreSQL](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/Aurora.AuroraPostgreSQL.html) clusters with `rds.logical_replication = 1` enabled in the [DB cluster parameter group](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/USER_WorkingWithDBClusterParamGroups.html)
- The [`dms-vpc-role`](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/USER_DMS_migration-IAM.dms-vpc-role.html) IAM role for AWS DMS VPC management
- [AWS Cloud Development Kit](https://docs.aws.amazon.com/cdk/v2/guide/home.html) (AWS CDK) v2 and Node.js 18+
- [AWS Command Line Interface](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) (AWS CLI) v2

## Walkthrough

### Step 1: Configure Amazon Aurora for change data capture

Verify that `rds.logical_replication` is set to `1` in your [DB cluster parameter group](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/USER_WorkingWithDBClusterParamGroups.html) and reboot the cluster if you just enabled it. For more information, see [Enabling CDC using logical replication](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html#CHAP_Source.PostgreSQL.CDC).

In this solution, different lines of business are hosted on separate Aurora clusters-a common pattern for workload isolation and independent scaling. Connect to each cluster using the [Amazon RDS query editor](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/query-editor.html) and run `scripts/0-setup-aurora-tables.sql`, which creates:

- **Clinical Operations cluster** (`clinical_db`): `clinical_trials`, `trial_subjects`
- **Manufacturing & Supply Chain cluster** (`manufacturing_db`): `drug_products`, `manufacturing_batches`

Each table is configured with `REPLICA IDENTITY FULL`, which is required for AWS DMS to capture the complete row image for UPDATE and DELETE operations. For more information, see [Using a PostgreSQL database as an AWS DMS source](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Source.PostgreSQL.html).

### Step 2: Create VPC endpoints and Secrets Manager secrets

Create [VPC interface endpoints](https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html) for Amazon Kinesis Data Streams and [AWS Secrets Manager](https://docs.aws.amazon.com/secretsmanager/latest/userguide/intro.html) so DMS can access these services from private subnets. For more information, see [Configuring VPC endpoints for AWS DMS](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_VPC_Endpoints.html).

Then create a Secrets Manager secret for each Aurora database:

```bash
aws secretsmanager create-secret \
  --name aurora-cdc-clinical-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<clinical-cluster-endpoint>","port":5432,"dbname":"clinical_db"}'

aws secretsmanager create-secret \
  --name aurora-cdc-manufacturing-db-credentials \
  --secret-string '{"username":"dbadmin","password":"<password>","host":"<manufacturing-cluster-endpoint>","port":5432,"dbname":"manufacturing_db"}'
```

Note the secret ARNs-you need them in the CDK configuration. For production deployments, consider enabling [automatic rotation](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotating-secrets.html) to periodically refresh credentials without pipeline downtime.

### Step 3: Deploy the CDK stacks

Clone the companion repository and install dependencies:

```bash
git clone <REPOSITORY_URL>
cd cdk
npm install
```

Open `cdk/lib/v2/config.ts` and update the configuration values to match your environment, including VPC IDs, subnet IDs, VPC endpoint security group IDs, Aurora source details, secret ARNs, and the S3 table bucket name.

Deploy all stacks except the Firehose delivery stream (which requires Lake Formation permissions to be in place first):

```bash
npx cdk --app "npx ts-node bin/app-v2.ts" deploy CdcKinesisStream CdcDms CdcS3Tables CdcLambdaTransform CdcFirehoseRole
```

The [AWS CDK](https://docs.aws.amazon.com/cdk/v2/guide/home.html) deploys the following stacks in dependency order:

| Stack | Resources |
|-------|-----------|
| `CdcKinesisStream` | Kinesis data stream with [encryption at rest](https://docs.aws.amazon.com/streams/latest/dev/server-side-encryption.html) |
| `CdcDms` | DMS replication instances, Aurora source endpoints (Secrets Manager), Kinesis target endpoint, replication tasks, security groups with egress restricted to ports 5432 and 443 |
| `CdcS3Tables` | S3 table bucket, `pharma_lakehouse` namespace, 4 Iceberg tables |
| `CdcLambdaTransform` | Lambda function for CDC transformation and multi-table routing |
| `CdcFirehoseRole` | IAM role with scoped permissions for Kinesis, S3 Tables, Glue, Lake Formation, Lambda |
| `CdcFirehose` | Firehose delivery stream, S3 backup bucket with [Block Public Access](https://docs.aws.amazon.com/AmazonS3/latest/userguide/access-control-block-public-access.html), SSL enforcement, encryption, and versioning |

Total deployment time is approximately 15 minutes. All resources are tagged with `CostCenter: cdc-s3tables-poc`.

> **Note**: The CDK stacks use [cdk-nag](https://github.com/cdklabs/cdk-nag) with the AWS Solutions rule set to validate security best practices during synthesis. The stacks pass all checks, with documented suppressions only for architecturally required wildcards (such as `lakeformation:GetDataAccess`, which does not support resource-level permissions per the [IAM Service Authorization Reference](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awslakeformation.html)).

### Step 4: Grant Lake Formation permissions and deploy Firehose

The Firehose delivery stream requires [AWS Lake Formation](https://docs.aws.amazon.com/lake-formation/latest/dg/what-is-lake-formation.html) permissions on the S3 Tables catalog before it can be created. Run the Lake Formation grants script (separate from CDK due to limited CloudFormation support for S3 Tables sub-catalogs):

```bash
chmod +x scripts/setup-lakeformation-grants.sh
./scripts/setup-lakeformation-grants.sh
```

The caller must be a [Lake Formation data lake administrator](https://docs.aws.amazon.com/lake-formation/latest/dg/initial-lf-config.html). After the grants are in place, deploy the Firehose delivery stream:

```bash
npx cdk --app "npx ts-node bin/app-v2.ts" deploy CdcFirehose
```

### Step 5: Start replication

Test DMS connections and start the replication tasks:

```bash
aws dms test-connection \
  --replication-instance-arn <instance-arn> --endpoint-arn <endpoint-arn>

aws dms start-replication-task \
  --replication-task-arn <task-arn> --start-replication-task-type start-replication
```

### Step 6: Verify initial data load

Insert test data into both Aurora clusters using `scripts/1-insert-test-data.sql`, then wait one to two minutes for CDC propagation. The script inserts data into both clusters:

- **Clinical Operations cluster** (`clinical_db`): 4 clinical trials (Phase I through Phase III, across oncology, endocrinology, immunology, and neuroscience) and 7 trial subjects with varying enrollment statuses
- **Manufacturing & Supply Chain cluster** (`manufacturing_db`): 4 drug products and 6 manufacturing batches across multiple facilities with different QA statuses

Open the [Amazon Athena](https://docs.aws.amazon.com/athena/latest/ug/what-is.html) query editor, select the S3 Tables catalog (`s3tablescatalog/<your-table-bucket-name>`) and `pharma_lakehouse` database, and run the verification queries from `scripts/2-verify-s3tables-initial.sql` to confirm row counts across all four tables.

![clinical_trials - 4 rows](Screenshots/01-initial-clinical-trials.png)
*Figure 2. Initial clinical_trials data in Amazon Athena, queried from the S3 Tables catalog.*

![drug_products - 4 rows](Screenshots/02-initial-drug-products.png)
*Figure 3. Initial drug_products data.*

![manufacturing_batches - 6 rows](Screenshots/03-initial-manufacturing-batches.png)
*Figure 4. Initial manufacturing_batches data.*

![trial_subjects - 7 rows](Screenshots/04-initial-trial-subjects.png)
*Figure 5. Initial trial_subjects data.*

The cross-domain join query demonstrates the core value of the pipeline-joining clinical trial enrollment data from one Aurora cluster with manufacturing batch inventory from another. This type of query would require [Athena federated queries](https://docs.aws.amazon.com/athena/latest/ug/connect-to-a-data-source.html) across separate Aurora clusters without the CDC pipeline, but runs as a simple join once the data lands in S3 Tables:

![Cross-domain join query](Screenshots/05-initial-join-query.png)
*Figure 6. Cross-domain join query across all four Iceberg tables in Amazon Athena.*

```sql
SELECT
    ct.trial_id, ct.trial_name, ct.phase,
    dp.product_name,
    COUNT(DISTINCT ts.subject_id) AS enrolled_subjects,
    COALESCE(SUM(mb.available_units), 0) AS total_available_units,
    COUNT(CASE WHEN mb.status = 'released' THEN 1 END) AS released_batches
FROM clinical_trials ct
JOIN trial_subjects ts ON ct.trial_id = ts.trial_id
JOIN drug_products dp ON ct.drug_product_id = dp.product_id
LEFT JOIN manufacturing_batches mb ON dp.product_id = mb.product_id
WHERE ct.status = 'active'
GROUP BY ct.trial_id, ct.trial_name, ct.phase,
         dp.product_name, ct.target_enrollment
ORDER BY total_available_units ASC;
```

The initial results show three active trials with their drug supply readiness-enrolled subject counts from the clinical cluster correlated with available manufacturing inventory from the supply chain cluster. Trial CT-003 does not appear because its status is `recruiting` (filtered by `WHERE status = 'active'`).

![Initial join results - 3 active trials](Screenshots/06-initial-join-results.png)
*Figure 7. Initial cross-domain join results showing 3 active trials with drug supply readiness. CT-003 is excluded because its status is recruiting.*

### Step 7: Test upsert propagation

Run `scripts/3-upsert-test-data.sql` against both Aurora clusters to simulate real-world operational changes. This executes 8 operations across both clusters:

**Clinical Operations cluster:**
- Trial CT-003 status changes from `recruiting` to `active` (now eligible for the cross-domain query)
- Subject SUB-006 completes screening and moves to `enrolled` status
- Subject SUB-002 reports a new adverse event (count increases)
- Two new subjects (SUB-008, SUB-009) are enrolled

**Manufacturing & Supply Chain cluster:**
- Batch BATCH-004 passes QA review and is released with 29,000 available units
- Batch BATCH-005 completes manufacturing and enters QA review
- An emergency batch (BATCH-007) is created for a low-supply drug
- Existing inventory is consumed from BATCH-001 (48,000 → 43,000 units)

After one to two minutes, run `scripts/4-verify-upserts.sql` in Athena. The script first verifies each individual upsert landed correctly, then re-runs the cross-domain join. Key changes visible in the updated results:

![Updated join results - 4 active trials after upserts](Screenshots/09-upsert-join-results-wide.png)
*Figure 8. Updated cross-domain join results after upsert operations. CT-003 now appears, enrollment counts and inventory levels reflect all CDC changes.*

- **CT-003 now appears** - status changed from `recruiting` → `active`, with 2 enrolled subjects and 9,730 available units in QA review
- **CT-001** - enrolled subjects increased from 3 → 4 (SUB-008 added), available units decreased from 95,500 → 90,500 (inventory consumed)
- **CT-002** - available units increased from 28,000 → 57,000 (BATCH-004 released from QA), released batches increased from 1 → 2
- **CT-004** - in-progress batches increased from 0 → 1 (emergency BATCH-007 created)

This confirms that inserts, updates, and deletes all propagate correctly through the CDC pipeline, and the cross-domain join reflects changes from both clusters in near real-time. An analyst monitoring drug supply readiness would see these changes within one to two minutes of the operational updates-without running any ETL jobs or refreshing any materialized views.

## Cleaning up

To avoid ongoing charges, delete the CDK stacks:

```bash
cd cdk
npx cdk --app "npx ts-node bin/app-v2.ts" destroy --all
```

Delete the Secrets Manager secrets created manually:

```bash
aws secretsmanager delete-secret --secret-id aurora-cdc-clinical-db-credentials --force-delete-without-recovery
aws secretsmanager delete-secret --secret-id aurora-cdc-manufacturing-db-credentials --force-delete-without-recovery
```

## Conclusion

In this post, we showed you how to build a generalized CDC pipeline that replicates database changes into Apache Iceberg tables in Amazon S3 Tables using AWS DMS and Amazon Data Firehose. While the walkthrough uses Aurora PostgreSQL for illustration, the architecture is source-agnostic and works with any [DMS-supported source engine](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Introduction.Sources.html)-including Amazon RDS for Oracle, Amazon RDS for SQL Server, and self-managed databases. This makes the pattern complementary to [Amazon Zero-ETL integrations](https://docs.aws.amazon.com/prescriptive-guidance/latest/strategy-migration/zero-etl.html): use Zero-ETL where a native integration is available for your source and target, and use this CDC pattern for sources and targets where it is not.

The key architectural decisions include:

- **Single-stream multi-table routing** - A reusable Lambda function routes CDC events from all source tables through one Firehose delivery stream, eliminating per-table infrastructure while correctly handling inserts, updates, and deletes via Iceberg MERGE semantics.
- **Managed Iceberg write path** - Amazon Data Firehose handles Parquet conversion, manifest management, and atomic snapshot commits to Amazon S3 Tables, removing the need for custom Spark streaming jobs.
- **Source-agnostic design** - The CDK components are modular. Swapping Aurora PostgreSQL for Amazon RDS for Oracle or SQL Server requires only changing the DMS source endpoint configuration-the Kinesis, Lambda, Firehose, and S3 Tables stacks remain unchanged.
- **Unified lakehouse** - Data from isolated database clusters lands in a single governed namespace, enabling cross-domain joins that would be impractical with federated queries at analytical scale.

The result is a pipeline with near real-time end-to-end latency, full Iceberg v2 feature support including time travel and schema evolution, and a complete infrastructure-as-code deployment using [AWS CDK](https://docs.aws.amazon.com/cdk/v2/guide/home.html) that provisions the entire pipeline in approximately 15 minutes.

To get started, deploy the CDK stacks using the companion repository. For additional Firehose Iceberg configuration options, refer to the [Amazon Data Firehose Developer Guide](https://docs.aws.amazon.com/firehose/latest/dev/what-is-this-service.html). For DMS CDC configuration details, see [Using Amazon Kinesis Data Streams as a target for AWS DMS](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html).

We encourage you to try this solution with your own Aurora tables and share your experience in the comments below. As always, AWS welcomes your feedback.

---

**About the authors**

(Author bios here)

---

**Related posts**

- [Build a data lake for streaming data with Amazon S3 Tables and Amazon Data Firehose](https://aws.amazon.com/blogs/storage/build-a-data-lake-for-streaming-data-with-amazon-s3-tables-and-amazon-data-firehose/)
- [Stream change data to Amazon Kinesis Data Streams with AWS DMS](https://aws.amazon.com/blogs/database/stream-change-data-to-amazon-kinesis-data-streams-with-aws-dms/)

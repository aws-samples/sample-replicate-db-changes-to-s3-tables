#!/usr/bin/env node
// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import 'source-map-support/register';
import * as cdk from 'aws-cdk-lib';
import { Aspects, Tags } from 'aws-cdk-lib';
import { AwsSolutionsChecks, NagSuppressions } from 'cdk-nag';
import { KinesisStreamStack } from '../lib/v2/1-kinesis-stream-stack';
import { DmsStack } from '../lib/v2/2-dms-stack';
import { S3TablesStack } from '../lib/v2/3-s3-tables-stack';
import { LambdaTransformStack } from '../lib/v2/4-lambda-transform-stack';
import { FirehoseRoleStack } from '../lib/v2/5-firehose-role-stack';
import { FirehoseStack } from '../lib/v2/7-firehose-stack';
import { CONFIG, COST_TAG } from '../lib/v2/config';

const app = new cdk.App();
const env = { account: CONFIG.account, region: CONFIG.region };

// 1. Kinesis Data Stream
const kinesis = new KinesisStreamStack(app, 'CdcKinesisStream', { env });

// 2. DMS (replication instance, source/target endpoints, replication task)
const dms = new DmsStack(app, 'CdcDms', { env, kinesisStreamArn: kinesis.streamArn });
dms.addDependency(kinesis);

// 3. S3 Tables (bucket, namespace, Iceberg tables)
const s3Tables = new S3TablesStack(app, 'CdcS3Tables', { env });

// 4. Lambda Transform
const lambda = new LambdaTransformStack(app, 'CdcLambdaTransform', { env });

// 5. Firehose IAM Role
const firehoseRole = new FirehoseRoleStack(app, 'CdcFirehoseRole', {
  env,
  kinesisStreamArn: kinesis.streamArn,
  lambdaArn: lambda.functionArn,
});
firehoseRole.addDependency(kinesis);
firehoseRole.addDependency(lambda);

// 6. Firehose delivery stream (Kinesis → Lambda transform → Iceberg)
//    Note: Run scripts/setup-lakeformation-grants.sh AFTER deployment
//    to grant Lake Formation permissions to the Firehose role.
const firehose = new FirehoseStack(app, 'CdcFirehose', {
  env,
  roleArn: firehoseRole.roleArn,
  kinesisStreamArn: kinesis.streamArn,
  lambdaArn: lambda.functionArn,
});
firehose.addDependency(firehoseRole);
firehose.addDependency(s3Tables);

// Cost allocation tag on all resources
Tags.of(app).add(COST_TAG.key, COST_TAG.value);

// cdk-nag: AWS Solutions checks
Aspects.of(app).add(new AwsSolutionsChecks({ verbose: true }));

// --- cdk-nag suppressions for architecturally required wildcards ---

NagSuppressions.addStackSuppressions(lambda, [
  { id: 'AwsSolutions-L1', reason: 'PYTHON_3_13 is the latest stable runtime; cdk-nag rule may lag behind' },
  {
    id: 'AwsSolutions-IAM5',
    reason: 'CloudWatch Logs requires :* suffix on log group ARN — scoped to specific Lambda log group.',
    appliesTo: [`Resource::arn:aws:logs:${CONFIG.region}:${CONFIG.account}:log-group:/aws/lambda/${CONFIG.lambdaFunctionName}:*`],
  },
]);

NagSuppressions.addStackSuppressions(firehoseRole, [
  {
    id: 'AwsSolutions-IAM5',
    reason: 'S3 Tables federated catalog requires broad Glue/LakeFormation/S3Tables resource access. Wildcards match the proven CloudFormation pattern for Firehose → S3 Tables Iceberg delivery. All actions are scoped to specific service operations.',
  },
]);

NagSuppressions.addStackSuppressions(firehose, [
  {
    id: 'AwsSolutions-KDF1',
    reason: 'Firehose server-side encryption is not supported for KinesisStreamAsSource delivery streams. Data is encrypted at rest by Kinesis (source) and S3 Tables (destination).',
  },
]);

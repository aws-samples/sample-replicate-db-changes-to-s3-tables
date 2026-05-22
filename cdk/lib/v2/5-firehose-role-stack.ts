// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as iam from 'aws-cdk-lib/aws-iam';
import { Construct } from 'constructs';
import { CONFIG } from './config';

interface Props extends cdk.StackProps {
  kinesisStreamArn: string;
  lambdaArn: string;
}

export class FirehoseRoleStack extends cdk.Stack {
  public readonly roleArn: string;

  constructor(scope: Construct, id: string, props: Props) {
    super(scope, id, props);

    const role = new iam.Role(this, 'Role', {
      roleName: CONFIG.firehoseRoleName,
      assumedBy: new iam.ServicePrincipal('firehose.amazonaws.com'),
    });

    // Kinesis source
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['kinesis:DescribeStream', 'kinesis:GetShardIterator', 'kinesis:GetRecords', 'kinesis:ListShards'],
      resources: [props.kinesisStreamArn],
    }));

    // Glue Data Catalog — access to S3 Tables federated catalog
    // See: https://docs.aws.amazon.com/firehose/latest/dev/controlling-access.html#using-s3-tables
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['glue:GetDatabase', 'glue:GetDatabases', 'glue:GetTable', 'glue:GetTables', 'glue:UpdateTable'],
      resources: [
        `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:catalog`,
        `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:catalog/s3tablescatalog`,
        `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:catalog/s3tablescatalog/*`,
        `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:database/*`,
        `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:table/*/*`,
      ],
    }));

    // Lake Formation — required for S3 Tables federated catalog credential vending
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['lakeformation:GetDataAccess'],
      resources: ['*'],
    }));

    // S3 Tables — scoped to the specific table bucket
    const s3TablesBase = `arn:aws:s3tables:${CONFIG.region}:${CONFIG.account}:bucket/${CONFIG.s3TablesBucketName}`;
    role.addToPolicy(new iam.PolicyStatement({
      actions: [
        's3tables:GetTable', 's3tables:GetTableBucket', 's3tables:GetTableData',
        's3tables:GetTableMetadataLocation', 's3tables:UpdateTableMetadataLocation',
      ],
      resources: [s3TablesBase, `${s3TablesBase}/*`],
    }));

    // S3 — backup bucket
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['s3:AbortMultipartUpload', 's3:GetBucketLocation', 's3:GetObject', 's3:ListBucket', 's3:ListBucketMultipartUploads', 's3:PutObject'],
      resources: [
        `arn:aws:s3:::${CONFIG.firehoseBackupBucket}`,
        `arn:aws:s3:::${CONFIG.firehoseBackupBucket}/*`,
      ],
    }));

    // Lambda transform
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['lambda:InvokeFunction', 'lambda:GetFunctionConfiguration'],
      resources: [props.lambdaArn],
    }));

    // CloudWatch Logs
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['logs:CreateLogGroup', 'logs:CreateLogStream', 'logs:PutLogEvents'],
      resources: [`arn:aws:logs:${CONFIG.region}:${CONFIG.account}:log-group:/aws/kinesisfirehose/${CONFIG.firehoseDeliveryStreamName}:*`],
    }));

    this.roleArn = role.roleArn;
    new cdk.CfnOutput(this, 'RoleArn', { value: role.roleArn });
  }
}

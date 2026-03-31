// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as firehose from 'aws-cdk-lib/aws-kinesisfirehose';
import * as logs from 'aws-cdk-lib/aws-logs';
import * as s3 from 'aws-cdk-lib/aws-s3';
import { Construct } from 'constructs';
import { CONFIG } from './config';

interface Props extends cdk.StackProps {
  roleArn: string;
  kinesisStreamArn: string;
  lambdaArn: string;
}

export class FirehoseStack extends cdk.Stack {
  public readonly backupBucketArn: string;

  constructor(scope: Construct, id: string, props: Props) {
    super(scope, id, props);

    // Access logging bucket
    const accessLogBucket = new s3.Bucket(this, 'AccessLogBucket', {
      bucketName: `${CONFIG.firehoseBackupBucket}-access-logs`,
      removalPolicy: cdk.RemovalPolicy.DESTROY,
      autoDeleteObjects: true,
      enforceSSL: true,
      blockPublicAccess: s3.BlockPublicAccess.BLOCK_ALL,
      encryption: s3.BucketEncryption.S3_MANAGED,
    });

    // Backup bucket with access logging and SSL enforcement
    const backupBucket = new s3.Bucket(this, 'BackupBucket', {
      bucketName: CONFIG.firehoseBackupBucket,
      removalPolicy: cdk.RemovalPolicy.DESTROY,
      autoDeleteObjects: true,
      enforceSSL: true,
      blockPublicAccess: s3.BlockPublicAccess.BLOCK_ALL,
      encryption: s3.BucketEncryption.S3_MANAGED,
      versioned: true,
      serverAccessLogsBucket: accessLogBucket,
      serverAccessLogsPrefix: 'access-logs/',
    });
    this.backupBucketArn = backupBucket.bucketArn;

    const logGroup = new logs.LogGroup(this, 'LogGroup', {
      logGroupName: `/aws/kinesisfirehose/${CONFIG.firehoseDeliveryStreamName}`,
      retention: logs.RetentionDays.ONE_WEEK,
      removalPolicy: cdk.RemovalPolicy.DESTROY,
    });
    const logStream = new logs.LogStream(this, 'LogStream', { logGroup, logStreamName: 'IcebergDelivery' });

    new firehose.CfnDeliveryStream(this, 'Firehose', {
      deliveryStreamName: CONFIG.firehoseDeliveryStreamName,
      deliveryStreamType: 'KinesisStreamAsSource',
      kinesisStreamSourceConfiguration: {
        kinesisStreamArn: props.kinesisStreamArn,
        roleArn: props.roleArn,
      },
      icebergDestinationConfiguration: {
        roleArn: props.roleArn,
        catalogConfiguration: {
          catalogArn: `arn:aws:glue:${CONFIG.region}:${CONFIG.account}:catalog/s3tablescatalog/${CONFIG.s3TablesBucketName}`,
        },
        destinationTableConfigurationList: CONFIG.tables.map(t => ({
          destinationDatabaseName: CONFIG.s3TablesNamespace,
          destinationTableName: t,
          s3ErrorOutputPrefix: `errors/${t}/`,
          uniqueKeys: [CONFIG.tableKeys[t]],
        })),
        processingConfiguration: {
          enabled: true,
          processors: [{
            type: 'Lambda',
            parameters: [
              { parameterName: 'LambdaArn', parameterValue: props.lambdaArn },
              { parameterName: 'BufferSizeInMBs', parameterValue: `${CONFIG.firehoseBufferSizeMb}` },
              { parameterName: 'BufferIntervalInSeconds', parameterValue: `${CONFIG.firehoseBufferIntervalSeconds}` },
            ],
          }],
        },
        bufferingHints: { intervalInSeconds: CONFIG.firehoseBufferIntervalSeconds, sizeInMBs: CONFIG.firehoseBufferSizeMb },
        cloudWatchLoggingOptions: {
          enabled: true,
          logGroupName: logGroup.logGroupName,
          logStreamName: logStream.logStreamName,
        },
        s3Configuration: {
          bucketArn: backupBucket.bucketArn,
          roleArn: props.roleArn,
          prefix: 'backup/',
          errorOutputPrefix: 'errors/',
          bufferingHints: { intervalInSeconds: 300, sizeInMBs: 5 },
          compressionFormat: 'GZIP',
        },
      },
    });
  }
}

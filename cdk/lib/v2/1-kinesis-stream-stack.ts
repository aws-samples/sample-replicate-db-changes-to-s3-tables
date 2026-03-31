// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as kinesis from 'aws-cdk-lib/aws-kinesis';
import { Construct } from 'constructs';
import { CONFIG } from './config';

export class KinesisStreamStack extends cdk.Stack {
  public readonly streamArn: string;
  public readonly streamName: string;

  constructor(scope: Construct, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    const stream = new kinesis.Stream(this, 'CdcStream', {
      streamName: CONFIG.kinesisStreamName,
      shardCount: CONFIG.kinesisShardCount,
      retentionPeriod: cdk.Duration.hours(CONFIG.kinesisRetentionHours),
      streamMode: kinesis.StreamMode.PROVISIONED,
      encryption: kinesis.StreamEncryption.MANAGED,
    });

    this.streamArn = stream.streamArn;
    this.streamName = stream.streamName;

    new cdk.CfnOutput(this, 'StreamArn', { value: stream.streamArn });
  }
}

// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import * as iam from 'aws-cdk-lib/aws-iam';
import * as logs from 'aws-cdk-lib/aws-logs';
import { Construct } from 'constructs';
import { CONFIG } from './config';
import * as path from 'path';

export class LambdaTransformStack extends cdk.Stack {
  public readonly functionArn: string;

  constructor(scope: Construct, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    const role = new iam.Role(this, 'Role', {
      assumedBy: new iam.ServicePrincipal('lambda.amazonaws.com'),
    });
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['logs:CreateLogGroup', 'logs:CreateLogStream', 'logs:PutLogEvents'],
      resources: [`arn:aws:logs:${CONFIG.region}:${CONFIG.account}:log-group:/aws/lambda/${CONFIG.lambdaFunctionName}:*`],
    }));

    const fn = new lambda.Function(this, 'Function', {
      functionName: CONFIG.lambdaFunctionName,
      runtime: lambda.Runtime.PYTHON_3_13,
      handler: 'firehose-dms-transform.lambda_handler',
      code: lambda.Code.fromAsset(path.join(__dirname, '../../../lambda')),
      timeout: cdk.Duration.seconds(CONFIG.lambdaTimeoutSeconds),
      memorySize: CONFIG.lambdaMemorySize,
      role,
      logGroup: new logs.LogGroup(this, 'LogGroup', {
        logGroupName: `/aws/lambda/${CONFIG.lambdaFunctionName}`,
        retention: logs.RetentionDays.ONE_WEEK,
        removalPolicy: cdk.RemovalPolicy.DESTROY,
      }),
      environment: {
        DATABASE_NAME: CONFIG.s3TablesNamespace,
      },
      reservedConcurrentExecutions: CONFIG.lambdaReservedConcurrency,
    });

    this.functionArn = fn.functionArn;
    new cdk.CfnOutput(this, 'FunctionArn', { value: fn.functionArn });
  }
}

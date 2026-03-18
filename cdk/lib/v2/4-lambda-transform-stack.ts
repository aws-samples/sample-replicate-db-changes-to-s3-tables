import * as cdk from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import * as iam from 'aws-cdk-lib/aws-iam';
import { Construct } from 'constructs';
import { CONFIG } from './config';
import * as path from 'path';

export class LambdaTransformStack extends cdk.Stack {
  public readonly functionArn: string;

  constructor(scope: Construct, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    const role = new iam.Role(this, 'Role', {
      assumedBy: new iam.ServicePrincipal('lambda.amazonaws.com'),
      managedPolicies: [iam.ManagedPolicy.fromAwsManagedPolicyName('service-role/AWSLambdaBasicExecutionRole')],
    });

    const fn = new lambda.Function(this, 'Function', {
      functionName: CONFIG.lambdaFunctionName,
      runtime: lambda.Runtime.PYTHON_3_14,
      handler: 'firehose-dms-transform.lambda_handler',
      code: lambda.Code.fromAsset(path.join(__dirname, '../../../lambda')),
      timeout: cdk.Duration.seconds(CONFIG.lambdaTimeoutSeconds),
      memorySize: CONFIG.lambdaMemorySize,
      role,
      environment: {
        DATABASE_NAME: CONFIG.s3TablesNamespace,
      },
    });

    this.functionArn = fn.functionArn;
    new cdk.CfnOutput(this, 'FunctionArn', { value: fn.functionArn });
  }
}

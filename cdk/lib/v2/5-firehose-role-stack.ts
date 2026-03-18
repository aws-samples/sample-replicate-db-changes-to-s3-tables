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
      roleName: 'firehose-kinesis-s3tables-role',
      assumedBy: new iam.ServicePrincipal('firehose.amazonaws.com'),
    });

    // Kinesis source permissions
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['kinesis:DescribeStream', 'kinesis:GetShardIterator', 'kinesis:GetRecords', 'kinesis:ListShards'],
      resources: [props.kinesisStreamArn],
    }));

    // S3 Tables permissions
    const s3TablesBase = `arn:aws:s3tables:${CONFIG.region}:${CONFIG.account}:bucket/${CONFIG.s3TablesBucketName}`;
    role.addToPolicy(new iam.PolicyStatement({
      actions: [
        's3tables:GetTable', 's3tables:GetTableBucket', 's3tables:GetTableMetadataLocation',
        's3tables:PutTableData', 's3tables:UpdateTableMetadataLocation',
        's3tables:GetTableMaintenanceConfiguration', 's3tables:GetTableMaintenanceJobStatus',
      ],
      resources: [s3TablesBase, `${s3TablesBase}/*`],
    }));

    // Glue, Lake Formation, S3, VPC
    role.addToPolicy(new iam.PolicyStatement({
      actions: [
        'glue:GetDatabase', 'glue:GetTable', 'glue:GetTableVersion', 'glue:GetTableVersions', 'glue:UpdateTable',
        'lakeformation:GetDataAccess',
        's3:GetObject', 's3:PutObject', 's3:DeleteObject', 's3:ListBucket', 's3:GetBucketLocation',
      ],
      resources: ['*'],
    }));

    // Lambda transform
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['lambda:InvokeFunction', 'lambda:GetFunctionConfiguration'],
      resources: [props.lambdaArn],
    }));

    // CloudWatch Logs
    role.addToPolicy(new iam.PolicyStatement({
      actions: ['logs:CreateLogGroup', 'logs:CreateLogStream', 'logs:PutLogEvents'],
      resources: [`arn:aws:logs:${CONFIG.region}:${CONFIG.account}:log-group:/aws/kinesisfirehose/*`],
    }));

    this.roleArn = role.roleArn;
    new cdk.CfnOutput(this, 'RoleArn', { value: role.roleArn });
  }
}

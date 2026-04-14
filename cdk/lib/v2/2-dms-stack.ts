// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0
import * as cdk from 'aws-cdk-lib';
import * as dms from 'aws-cdk-lib/aws-dms';
import * as ec2 from 'aws-cdk-lib/aws-ec2';
import * as iam from 'aws-cdk-lib/aws-iam';
import { Construct } from 'constructs';
import { CONFIG } from './config';

interface Props extends cdk.StackProps {
  kinesisStreamArn: string;
}

export class DmsStack extends cdk.Stack {
  constructor(scope: Construct, id: string, props: Props) {
    super(scope, id, props);

    const vpc = ec2.Vpc.fromLookup(this, 'Vpc', { vpcId: CONFIG.vpcId });

    const dmsSg = new ec2.SecurityGroup(this, 'DmsSg', {
      vpc,
      description: 'Security group for DMS replication instances',
      allowAllOutbound: false,
    });

    // Egress: SQL Server (1433)
    dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(1433), 'SQL Server');
    // Egress: VPC endpoints for Kinesis and Secrets Manager (HTTPS)
    dmsSg.addEgressRule(ec2.Peer.ipv4(vpc.vpcCidrBlock), ec2.Port.tcp(443), 'HTTPS to VPC endpoints');

    for (const src of CONFIG.databaseSources) {
      const srcSg = ec2.SecurityGroup.fromSecurityGroupId(this, `SrcSg-${src.name}`, src.securityGroupId);
      srcSg.addIngressRule(dmsSg, ec2.Port.tcp(src.port), `Allow DMS to access ${src.name}`);
    }

    // Allow DMS to reach VPC endpoints for Kinesis and Secrets Manager
    const kinesisVpceSg = ec2.SecurityGroup.fromSecurityGroupId(this, 'KinesisVpceSg', CONFIG.kinesisVpceSecurityGroupId);
    kinesisVpceSg.addIngressRule(dmsSg, ec2.Port.tcp(443), 'Allow DMS to reach Kinesis VPC endpoint');

    const smVpceSg = ec2.SecurityGroup.fromSecurityGroupId(this, 'SmVpceSg', CONFIG.secretsManagerVpceSecurityGroupId);
    smVpceSg.addIngressRule(dmsSg, ec2.Port.tcp(443), 'Allow DMS to reach Secrets Manager VPC endpoint');

    // --- IAM role for DMS to read Secrets Manager ---
    const secretsAccessRole = new iam.Role(this, 'DmsSecretsRole', {
      roleName: CONFIG.dmsSecretsRoleName,
      assumedBy: new iam.CompositePrincipal(
        new iam.ServicePrincipal('dms.amazonaws.com'),
        new iam.ServicePrincipal(`dms.${CONFIG.region}.amazonaws.com`),
      ),
    });
    const uniqueSecretArns = [...new Set(CONFIG.databaseSources.map(s => s.secretArn))];
    secretsAccessRole.addToPolicy(new iam.PolicyStatement({
      actions: ['secretsmanager:GetSecretValue'],
      resources: uniqueSecretArns,
    }));

    // --- IAM role for DMS to write to Kinesis ---
    const kinesisTargetRole = new iam.Role(this, 'DmsKinesisRole', {
      roleName: CONFIG.dmsKinesisRoleName,
      assumedBy: new iam.ServicePrincipal('dms.amazonaws.com'),
    });
    kinesisTargetRole.addToPolicy(new iam.PolicyStatement({
      actions: ['kinesis:DescribeStream', 'kinesis:PutRecord', 'kinesis:PutRecords'],
      resources: [props.kinesisStreamArn],
    }));

    // --- Shared subnet group ---
    const subnetGroup = new dms.CfnReplicationSubnetGroup(this, 'SubnetGroup', {
      replicationSubnetGroupIdentifier: CONFIG.dmsSubnetGroupName,
      replicationSubnetGroupDescription: 'Subnets for DMS replication instances',
      subnetIds: CONFIG.subnetIds,
    });

    // --- Shared Kinesis target endpoint ---
    const targetEndpoint = new dms.CfnEndpoint(this, 'KinesisTarget', {
      endpointIdentifier: `${CONFIG.kinesisStreamName}-target`,
      endpointType: 'target',
      engineName: 'kinesis',
      kinesisSettings: {
        streamArn: props.kinesisStreamArn,
        serviceAccessRoleArn: kinesisTargetRole.roleArn,
        messageFormat: 'JSON_UNFORMATTED',
        includeTransactionDetails: false,
        includeControlDetails: false,
        includeNullAndEmpty: true,
        includeTableAlterOperations: false,
      },
    });

    // --- Per-source: replication instance, source endpoint, task ---
    for (const src of CONFIG.databaseSources) {
      const suffix = src.name;

      const replInstance = new dms.CfnReplicationInstance(this, `ReplInstance-${suffix}`, {
        replicationInstanceIdentifier: `cdc-${suffix}`,
        replicationInstanceClass: CONFIG.dmsInstanceClass,
        replicationSubnetGroupIdentifier: subnetGroup.replicationSubnetGroupIdentifier,
        vpcSecurityGroupIds: [dmsSg.securityGroupId],
        publiclyAccessible: false,
        multiAz: false,
        allocatedStorage: CONFIG.dmsAllocatedStorage,
        engineVersion: CONFIG.dmsEngineVersion,
        kmsKeyId: 'alias/aws/dms',
      });
      replInstance.addDependency(subnetGroup);

      // Use MicrosoftSqlServerSettings with Secrets Manager - no plaintext credentials
      const sourceEndpoint = new dms.CfnEndpoint(this, `Source-${suffix}`, {
        endpointIdentifier: `sqlserver-source-${suffix}`,
        endpointType: 'source',
        engineName: CONFIG.dmsEngineName,
        databaseName: src.dbName,
        microsoftSqlServerSettings: {
          secretsManagerSecretId: src.secretArn,
          secretsManagerAccessRoleArn: secretsAccessRole.roleArn,
        },
      });

      const tables = src.tables.split(',').map(t => t.trim());
      const tableMappings = JSON.stringify({
        rules: tables.map((t, i) => {
          const [schema, table] = t.split('.');
          return {
            'rule-type': 'selection',
            'rule-id': `${i + 1}`,
            'rule-name': `select-${table}`,
            'rule-action': 'include',
            'object-locator': { 'schema-name': schema, 'table-name': table },
          };
        }),
      });

      const task = new dms.CfnReplicationTask(this, `Task-${suffix}`, {
        replicationTaskIdentifier: `cdc-${suffix}-to-kinesis`,
        migrationType: 'full-load-and-cdc',
        replicationInstanceArn: replInstance.ref,
        sourceEndpointArn: sourceEndpoint.ref,
        targetEndpointArn: targetEndpoint.ref,
        tableMappings,
        replicationTaskSettings: JSON.stringify({
          TargetMetadata: { SupportLobs: false },
          Logging: {
            EnableLogging: true,
            LogComponents: [
              { Id: 'TRANSFORMATION', Severity: 'LOGGER_SEVERITY_DEFAULT' },
              { Id: 'SOURCE_UNLOAD', Severity: 'LOGGER_SEVERITY_DEFAULT' },
              { Id: 'TARGET_LOAD', Severity: 'LOGGER_SEVERITY_DEFAULT' },
              { Id: 'SOURCE_CAPTURE', Severity: 'LOGGER_SEVERITY_DEFAULT' },
              { Id: 'TARGET_APPLY', Severity: 'LOGGER_SEVERITY_DEFAULT' },
            ],
          },
        }),
      });
      task.addDependency(replInstance);
    }
  }
}

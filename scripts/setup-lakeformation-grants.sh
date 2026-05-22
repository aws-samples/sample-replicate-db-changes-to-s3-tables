#!/bin/bash
# =============================================================================
# setup-lakeformation-grants.sh
# Enables S3 Tables integration with Lake Formation and grants permissions
# to the Firehose role. Run AFTER CDK deployment completes.
#
# Usage: ./setup-lakeformation-grants.sh
#
# Prerequisites:
#   - CDK stacks deployed (CdcFirehoseRole, CdcS3Tables)
#   - Caller must be a Lake Formation admin
#   - Data Lake Settings must have empty CreateDatabaseDefaultPermissions
#     and CreateTableDefaultPermissions (not IAM_ALLOWED_PRINCIPALS)
# =============================================================================
set -euo pipefail

REGION="<your-region>"
ACCOUNT_ID="<your-account-id>"
TABLE_BUCKET_NAME="<your-s3-table-bucket-name>"
NAMESPACE="pharma_lakehouse"
FIREHOSE_ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/firehose-kinesis-s3tables-role"
CATALOG_ID="${ACCOUNT_ID}:s3tablescatalog/${TABLE_BUCKET_NAME}"

echo "=== Step 1: Enable S3 Tables integration with Lake Formation ==="
echo ""
echo "This is a one-time per-region setup. If you have already enabled the"
echo "integration (e.g., via the Lake Formation console), skip to Step 2."
echo ""

# Check if already registered
REGISTERED=$(aws lakeformation list-resources --region "${REGION}" \
  --query "ResourceInfoList[?contains(ResourceArn, 's3tables')]" --output text 2>/dev/null || true)

if [ -z "${REGISTERED}" ]; then
  echo "Registering S3 Tables with Lake Formation..."
  echo "NOTE: The S3TablesRoleForLakeFormation service role must exist."
  echo "      Create it via Lake Formation console > S3 Tables integration,"
  echo "      or see: https://docs.aws.amazon.com/lake-formation/latest/dg/enable-s3-tables-catalog-integration.html"
  echo ""
  aws lakeformation register-resource \
    --resource-arn "arn:aws:s3tables:${REGION}:${ACCOUNT_ID}:bucket/*" \
    --role-arn "arn:aws:iam::${ACCOUNT_ID}:role/service-role/S3TablesRoleForLakeFormation" \
    --with-federation \
    --region "${REGION}"
  echo "Registered successfully."
else
  echo "S3 Tables already registered with Lake Formation. Skipping."
fi

echo ""
echo "=== Step 2: Grant Lake Formation permissions to Firehose role ==="
echo "Firehose Role: ${FIREHOSE_ROLE_ARN}"
echo "Catalog ID:    ${CATALOG_ID}"
echo "Namespace:     ${NAMESPACE}"
echo ""

# Grant ALL on database
echo "Granting ALL on database ${NAMESPACE}..."
aws lakeformation grant-permissions \
  --region "${REGION}" \
  --principal DataLakePrincipalIdentifier="${FIREHOSE_ROLE_ARN}" \
  --resource "{\"Database\":{\"CatalogId\":\"${CATALOG_ID}\",\"Name\":\"${NAMESPACE}\"}}" \
  --permissions ALL

# Grant ALL on all tables in the namespace
echo "Granting ALL on all tables in ${NAMESPACE}..."
aws lakeformation grant-permissions \
  --region "${REGION}" \
  --principal DataLakePrincipalIdentifier="${FIREHOSE_ROLE_ARN}" \
  --resource "{\"Table\":{\"CatalogId\":\"${CATALOG_ID}\",\"DatabaseName\":\"${NAMESPACE}\",\"TableWildcard\":{}}}" \
  --permissions ALL

echo ""
echo "=== Lake Formation setup complete ==="
echo ""
echo "You can now deploy the CdcFirehose stack:"
echo "  npx cdk deploy CdcFirehose"

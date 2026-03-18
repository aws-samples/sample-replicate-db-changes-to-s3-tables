#!/bin/bash
# =============================================================================
# setup-lakeformation-grants.sh
# Grants Lake Formation permissions to the Firehose role on the S3 Tables
# catalog database and tables. Run AFTER CDK deployment completes.
#
# Usage: ./setup-lakeformation-grants.sh
#
# Prerequisites:
#   - CDK stacks deployed (CdcFirehoseRole, CdcS3Tables)
#   - Caller must be a Lake Formation admin
# =============================================================================
set -euo pipefail

REGION="<your-region>"
ACCOUNT_ID="<your-account-id>"
TABLE_BUCKET_NAME="<your-s3-table-bucket-name>"
NAMESPACE="pharma_lakehouse"
FIREHOSE_ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/firehose-kinesis-s3tables-role"
CATALOG_ID="${ACCOUNT_ID}:s3tablescatalog/${TABLE_BUCKET_NAME}"

echo "=== Granting Lake Formation permissions ==="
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
echo "=== Lake Formation grants complete ==="

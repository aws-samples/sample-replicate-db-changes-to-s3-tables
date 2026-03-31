# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0

import json
import base64
import binascii
import logging
import os

logger = logging.getLogger()
logger.setLevel(logging.INFO)

OPERATION_MAP = {'load': 'insert', 'insert': 'insert', 'update': 'update', 'delete': 'delete'}
DATABASE_NAME = os.environ.get('DATABASE_NAME', 'pharma_lakehouse')


def lambda_handler(event, context):
    output = []

    for record in event['records']:
        record_id = record.get('recordId', 'unknown')
        try:
            if 'data' not in record:
                raise ValueError('Missing data field in record')

            payload = base64.b64decode(record['data']).decode('utf-8')
            cdc_event = json.loads(payload)

            if not isinstance(cdc_event, dict):
                raise ValueError('CDC event is not a JSON object')

            metadata = cdc_event.get('metadata', {})
            record_type = metadata.get('record-type', 'data')

            if record_type != 'data':
                output.append({'recordId': record_id, 'result': 'Dropped', 'data': record['data']})
                continue

            operation = OPERATION_MAP.get(metadata.get('operation', 'insert'), 'insert')
            table_name = metadata.get('table-name', 'unknown')
            data = cdc_event.get('data', {})

            if not data:
                output.append({'recordId': record_id, 'result': 'Dropped', 'data': record['data']})
                continue

            encoded = base64.b64encode((json.dumps(data) + '\n').encode('utf-8')).decode('utf-8')

            output.append({
                'recordId': record_id,
                'result': 'Ok',
                'data': encoded,
                'metadata': {
                    'otfMetadata': {
                        'destinationDatabaseName': DATABASE_NAME,
                        'destinationTableName': table_name,
                        'operation': operation,
                    }
                },
            })

        except (binascii.Error, UnicodeDecodeError) as e:
            logger.warning(f"Invalid encoding in record {record_id}: {str(e)}")
            output.append({'recordId': record_id, 'result': 'ProcessingFailed', 'data': record.get('data', '')})
        except json.JSONDecodeError as e:
            logger.warning(f"Invalid JSON in record {record_id}: {str(e)}")
            output.append({'recordId': record_id, 'result': 'ProcessingFailed', 'data': record.get('data', '')})
        except (KeyError, TypeError, ValueError) as e:
            logger.error(f"Data validation error in record {record_id}: {str(e)}")
            output.append({'recordId': record_id, 'result': 'ProcessingFailed', 'data': record.get('data', '')})
        except Exception as e:
            logger.critical(f"Unexpected error in record {record_id}: {str(e)}")
            output.append({'recordId': record_id, 'result': 'ProcessingFailed', 'data': record.get('data', '')})

    logger.info(f"Processed {len(output)} records")
    return {'records': output}

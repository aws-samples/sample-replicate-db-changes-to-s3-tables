import json
import base64
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)

# DMS operations: load (full-load), insert, update, delete
OPERATION_MAP = {'load': 'insert', 'insert': 'insert', 'update': 'update', 'delete': 'delete'}
DATABASE_NAME = 'aurora_cdc'


def lambda_handler(event, context):
    output = []

    for record in event['records']:
        try:
            payload = base64.b64decode(record['data']).decode('utf-8')
            cdc_event = json.loads(payload)

            metadata = cdc_event.get('metadata', {})
            record_type = metadata.get('record-type', 'data')

            # Drop control records (create-table, etc.)
            if record_type != 'data':
                output.append({'recordId': record['recordId'], 'result': 'Dropped', 'data': record['data']})
                continue

            operation = OPERATION_MAP.get(metadata.get('operation', 'insert'), 'insert')
            table_name = metadata.get('table-name', 'unknown')
            data = cdc_event.get('data', {})

            if not data:
                output.append({'recordId': record['recordId'], 'result': 'Dropped', 'data': record['data']})
                continue

            encoded = base64.b64encode((json.dumps(data) + '\n').encode('utf-8')).decode('utf-8')

            output.append({
                'recordId': record['recordId'],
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

        except Exception as e:
            logger.error(f"Error: {str(e)}")
            output.append({'recordId': record['recordId'], 'result': 'ProcessingFailed', 'data': record.get('data', '')})

    logger.info(f"Processed {len(output)} records")
    return {'records': output}

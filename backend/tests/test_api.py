import importlib.util
import os
from pathlib import Path
import unittest
from unittest.mock import patch, MagicMock
from decimal import Decimal
import json

with patch.dict(os.environ, {"AWS_DEFAULT_REGION":"eu-north-1", "AWS_EC2_METADATA_DISABLED":"true", "TASKS_TABLE":"test", "UPLOAD_BUCKET":"test", "TASK_ENCRYPTION_SECRET_ARN":"test", "TENANT_ID":"test", "API_CLIENT_ID":"test", "REQUIRED_SCOPE":"access_as_user"}):
    with patch('boto3.client'), patch('boto3.resource'):
        spec = importlib.util.spec_from_file_location('api_handler', Path(__file__).resolve().parents[1]/'api'/'handler.py')
        api = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(api)

class ApiTests(unittest.TestCase):
    def test_missing_token(self):
        self.assertEqual(api.lambda_handler({}, None)['statusCode'], 401)

    def test_pagination_and_projection(self):
        with patch.object(api, 'table') as table:
            table.query.side_effect = [{'Items':[{'fileId':'a','PK':'private','fileSize':Decimal(10)}], 'LastEvaluatedKey':{'PK':'x'}}, {'Items':[{'fileId':'b','objectKey':'private'}]}]
            result = api.list_files('user')
            self.assertEqual(result,[{'fileId':'a','fileSize':Decimal(10)},{'fileId':'b'}])
            self.assertEqual(table.query.call_args.kwargs['ExclusiveStartKey'], {'PK':'x'})
            self.assertEqual(json.loads(api.response(200,result)['body'])[0]['fileSize'],10)

    def test_upload_policy(self):
        with patch.object(api,'s3') as s3, patch.object(api,'table') as table:
            s3.generate_presigned_post.return_value={'url':'https://example.com','fields':{'key':'test'}}
            result=api.create_upload_url('user',{'filename':'a.pdf','contentType':'application/pdf'})
            self.assertIn(['content-length-range',1,20*1024*1024],s3.generate_presigned_post.call_args.kwargs['Conditions'])
            self.assertIn('uploadFields',result)
            self.assertIn('expiresAt',table.put_item.call_args.kwargs['Item'])

    def test_unsupported_type(self):
        with self.assertRaises(ValueError):
            api.create_upload_url('user',{'filename':'a.exe','contentType':'application/octet-stream'})

    def test_scope_rejection(self):
        with patch.object(api,'authenticate',side_effect=PermissionError('missing scope')):
            self.assertEqual(api.lambda_handler({},None)['statusCode'],403)

if __name__ == '__main__': unittest.main()

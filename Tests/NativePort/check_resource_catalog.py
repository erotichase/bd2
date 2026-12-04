"""验证官方目录的首次准备、重复启动和本地损坏恢复。"""
import base64
import hashlib
import io
import json
import plistlib
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from urllib.request import Request
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'Native'))
from preprocess_shaders import shipped_index
import resource_catalog as api
from maintenance_pb2 import MaintenanceReply


class CatalogTests(unittest.TestCase):
    def test_required_metal_index_must_include_builtin_shader(self):
        with tempfile.TemporaryDirectory() as temp:
            data = Path(temp)
            index = data / 'StreamingAssets/bd2-metal/bundles.tsv'
            index.parent.mkdir(parents=True)
            with self.assertRaises(FileNotFoundError):
                shipped_index(data, required=True)
            digest = '1' * 32
            other = f'local\tother.bundle\t{digest}\t{digest}\t42\t100\n'
            index.write_text(other)
            with self.assertRaisesRegex(ValueError, '内置着色器'):
                shipped_index(data, required=True)
            builtin = 'game_unitybuiltinshaders.bundle'
            index.write_text(other + f'local\t{builtin}\t{digest}\t{digest}\t42\t100\n')
            _, local = shipped_index(data, required=True)
            self.assertIn(builtin, local)

    def test_old_client_stops_before_using_new_resource_catalog(self):
        reply = MaintenanceReply()
        reply.market_info.version = '2.40.16'
        reply.market_info.bundle_version = '20261202213817'
        payload = json.dumps({'errorType': 0, 'data': base64.b64encode(reply.SerializeToString()).decode()}).encode()
        for installed in ('2.39.10', '2.40.9'):
            with self.subTest(installed=installed), patch.object(api, 'urlopen', return_value=io.BytesIO(payload)):
                with self.assertRaisesRegex(ValueError, r'2\.40\.16'):
                    api.resource_version(installed, 'HD')
        with patch.object(api, 'urlopen', return_value=io.BytesIO(payload)):
            self.assertEqual(api.resource_version('2.40.16', 'HD'), '20261202213817')

    def test_bundle_options_preserve_type_header(self):
        header = b'\x07\x03dll\x04type'
        payload = '{"m_Crc":42}'.encode('utf-16-le')
        start = 3
        extra = bytes(start) + header + struct.pack('<I', len(payload)) + payload + b'next'
        options, length_offset = api.bundle_options(extra, start)
        self.assertEqual(options, {'m_Crc': 42})
        self.assertEqual(extra[start:length_offset], header)

    def test_incremental(self):
        payloads = {'catalog_alpha.hash': b'0' * 32,
                    'catalog_alpha.json': b'{"m_EntryDataString":"fixture"}',
                    'catalog_alpha_file_hash.json': b'{"bundles":[]}'}
        gets = []

        def fetch(request, **_):
            url = request.full_url if isinstance(request, Request) else request
            name = url.rsplit('/', 1)[1]
            data = payloads[name]
            head = isinstance(request, Request) and request.get_method() == 'HEAD'
            if not head:
                gets.append(name)
            response = io.BytesIO(b'' if head else data)
            response.headers = {'Content-Length': str(len(data)), 'ETag': hashlib.md5(data).hexdigest()}
            return response

        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            data = root / 'Contents/Resources/Data'
            data.mkdir(parents=True)
            (root / 'Contents/Info.plist').write_bytes(plistlib.dumps({'CFBundleShortVersionString': '2.39.10'}))
            with patch.object(Path, 'home', return_value=root), patch.object(api, 'urlopen', side_effect=fetch), \
                 patch.object(api, 'resource_version', return_value='20261118162058'):
                def prepare():
                    return api.prepare_catalog(data, root / 'game/catalog_alpha.json', root / 'state')

                catalog = prepare()
                self.assertEqual(gets, list(payloads))
                gets.clear()
                self.assertEqual(prepare(), catalog)
                self.assertEqual(gets, ['catalog_alpha.hash'])
                gets.clear()
                catalog.write_bytes(b'bad')
                prepare()
                self.assertEqual(catalog.read_bytes(), payloads['catalog_alpha.json'])
                self.assertEqual(gets, ['catalog_alpha.hash', 'catalog_alpha.json'])


if __name__ == '__main__':
    unittest.main()

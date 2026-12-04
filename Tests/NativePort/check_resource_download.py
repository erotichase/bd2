"""在隔离目录验证首次下载、复用、损坏修复与中断。不访问外部服务。"""
import base64
import hashlib
import io
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'Native'))
import resource_download as api
from resource_catalog import read_bundle_catalog


class Response(io.BytesIO):
    status = 200
    url = api.CDN + 'HD/20261118162058/nested/a.bundle'

    def __init__(self, data, etag):
        super().__init__(data)
        self.headers = {'ETag': '"' + etag + '"'}


class ResourceDownloadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.cache = self.root / 'cache'
        self.catalog = self.root / 'catalog_alpha.json'
        self.bytes = b'UnityFS\0' + b'official asset'
        self.digest = hashlib.md5(self.bytes).hexdigest()
        self.info = dict(m_BundleName='1' * 32, m_Hash='2' * 32, m_BundleSize=len(self.bytes), m_Crc=0)
        data = json.dumps(self.info).encode('utf-16-le')
        row = struct.pack('<I7i', 1, 0, 0, 0, 0, 0, 0, 0)
        self.catalog.write_text(json.dumps({
            'm_InternalIds': [api.REMOTE + 'nested/a.bundle'],
            'm_ExtraDataString': base64.b64encode(b'\x07\0\0' + struct.pack('<I', len(data)) + data).decode(),
            'm_EntryDataString': base64.b64encode(row).decode()
        }))
        (self.root / 'resource-origin.json').write_text(json.dumps({'base_url': api.CDN+'HD/20261118162058/'}))
        self.manifest = self.root / 'file.json'
        self.manifest.write_text(json.dumps({'bundles': [dict(bundleName='1'*32, hash='2'*32, bundleType='Remote',
                                                                      size=len(self.bytes), fileHash=self.digest)]}))
        self.path = self.cache / ('1'*32) / ('2'*32) / '__data'

    def run_sync(self):
        events = []
        catalog = read_bundle_catalog(self.catalog, for_download=True)
        result = api.sync_resources(catalog, self.cache, self.root/'state', lambda d,t: events.append((d,t)))
        self.assertEqual(events, [(0,1), (1,1)])
        return result

    def test_cold_warm_and_corruption(self):
        with patch.object(api.urllib.request, 'urlopen', side_effect=lambda *args, **kw: Response(self.bytes, self.digest)) as fetch:
            self.assertEqual(self.run_sync()['downloaded'], 1)
            self.assertEqual(fetch.call_args.args[0], Response.url)
            self.assertEqual(self.path.read_bytes(), self.bytes)
            self.assertEqual(self.run_sync()['reused'], 1)
            self.path.with_name('__info').unlink()
            self.assertEqual(self.run_sync()['downloaded_bytes'], 0)
            self.assertTrue(self.path.with_name('__info').is_file())
            self.assertEqual(fetch.call_count, 1)
            self.path.write_bytes(b'?' * len(self.bytes))
            self.assertEqual(self.run_sync()['downloaded'], 1)
            self.assertEqual(self.path.read_bytes(), self.bytes)
            self.assertEqual(fetch.call_count, 2)

    def test_preserves_previous_data_on_incomplete_transfer(self):
        self.path.parent.mkdir(parents=True)
        self.path.write_bytes(b'earlier')
        with patch.object(api.time, 'sleep'), patch.object(api.urllib.request, 'urlopen',
                side_effect=lambda *args, **kw: Response(self.bytes[:-1], self.digest)):
            with self.assertRaisesRegex(OSError, '校验失败'):
                self.run_sync()
        self.assertEqual(self.path.read_bytes(), b'earlier')
        self.assertEqual(list(self.path.parent.glob('.download-*')), [])

    def test_empty_bundle_manifest_uses_official_etag(self):
        self.manifest.write_text('{"bundles":[]}')
        with patch.object(api.urllib.request, 'urlopen', side_effect=lambda *args, **kw: Response(self.bytes, self.digest)):
            self.assertEqual(self.run_sync()['downloaded'],1)
            self.assertEqual(self.run_sync()['reused'],1)


if __name__ == '__main__':
    unittest.main()

import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import sync_inventory_f9_assets as sync


class DetailSourceSyncTests(unittest.TestCase):
    def test_failed_name_render_never_starts_publication(self):
        with TemporaryDirectory() as scratch:
            root = Path(scratch)
            def icons(source, output, reference):
                self.assertEqual(source, root.resolve())
                output.mkdir()
                self.icon_pack = output
                return 634, 'icons'
            with patch('tools.render_inventory_detail_pack.build', side_effect=icons), \
                    patch('tools.render_inventory_name_pack.build', side_effect=ValueError('invalid font')), \
                    patch.object(sync, 'main') as publish:
                with self.assertRaisesRegex(ValueError, 'invalid font'):
                    sync.render_details_from(root)
                publish.assert_not_called()
            self.assertFalse(self.icon_pack.exists())

    def test_explicit_null_label_file_is_rejected(self):
        with TemporaryDirectory() as scratch:
            root = Path(scratch)
            labels = root / 'labels.json'
            labels.write_text(json.dumps(None), encoding='utf-8')
            with patch('tools.render_inventory_detail_pack.build') as render:
                with self.assertRaisesRegex(ValueError, 'Name labels'):
                    sync.render_details_from(root, labels)
                render.assert_not_called()

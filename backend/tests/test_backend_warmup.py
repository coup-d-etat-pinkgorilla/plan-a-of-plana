from pathlib import Path
import os
import tempfile
import unittest
from unittest.mock import Mock, patch

from core.backend_warmup import warm_backend_data


class BackendWarmupTests(unittest.TestCase):
    def tearDown(self):
        warm_backend_data.cache_clear()

    def test_read_only_warmup_populates_data_once_per_process(self):
        warm_backend_data.cache_clear()
        result=warm_backend_data()
        self.assertGreater(result['students'],0)
        self.assertGreater(result['inventory'],0)
        self.assertEqual(warm_backend_data(),result)
        self.assertEqual(warm_backend_data.cache_info().misses,1)
        from core.planning_calc import _load_reference_tables, _weapon_level_cumulative_maps
        self.assertEqual(_load_reference_tables.cache_info().currsize,1)
        self.assertEqual(_weapon_level_cumulative_maps.cache_info().currsize,1)

    def test_application_warms_before_publishing_normal_protocol_and_keeps_scanner_lazy(self):
        from core.backend_process import _build_application
        order=[];protocol=Mock(startup_blocked=False)
        with tempfile.TemporaryDirectory(prefix='ba-warmup-synthetic-') as temp:
            with patch.dict(os.environ,{'BA_PLANNER_USER_DIR':str(Path(temp)/'user'),
                                        'BA_PLANNER_STORAGE_ROOT':str(Path(temp)/'user'/'repository'),
                                        'LOCALAPPDATA':str(Path(temp)/'local'),
                                        'BA_PLANNER_DISABLE_GAME_DISCOVERY':'1'}), \
                 patch('core.backend_warmup.warm_backend_data',side_effect=lambda:order.append('warm')), \
                 patch('core.tutorial_runtime.build_tutorial_application',side_effect=lambda **kw:(order.append('protocol') or protocol)), \
                 patch('core.backend_process.build_scanner_service',side_effect=AssertionError('native scanner is not a startup dependency')) as scanner:
                self.assertIs(_build_application(),protocol)
                self.assertEqual(order,['warm','protocol'])
                scanner.assert_not_called()

    def test_application_startup_and_profile_probe_do_not_construct_native_scanner(self):
        from core.backend_process import _build_application
        with tempfile.TemporaryDirectory(prefix='ba-warmup-probe-') as temp:
            with patch.dict(os.environ,{'BA_PLANNER_USER_DIR':str(Path(temp)/'user'),
                                        'BA_PLANNER_STORAGE_ROOT':str(Path(temp)/'user'/'repository'),
                                        'LOCALAPPDATA':str(Path(temp)/'local'),
                                        'BA_PLANNER_DISABLE_GAME_DISCOVERY':'1'}), \
                 patch('core.backend_process.build_scanner_service',side_effect=AssertionError('must remain lazy')) as scanner:
                protocol=_build_application()
                try:
                    reply=protocol.handle({'protocol':1,'id':'probe','type':'request','method':'repository.profile.list','payload':{}})
                    self.assertNotIn('error',reply['payload'])
                    self.assertEqual(reply['payload']['profiles'],[])
                    scanner.assert_not_called()
                finally:protocol.close()

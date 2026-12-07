import time
import unittest
from threading import Event
import test_asset_preparation_f2 as preparation_fixture


class PreparationHeartbeatTest(unittest.TestCase):
    def test_silent_group_repeats_truthful_progress_then_stops(self):
        fixture = preparation_fixture.PreparationTests()
        fixture.setUp()
        self.addCleanup(fixture.doCleanups)
        service = fixture.service
        reached = Event()
        release = Event()
        self.addCleanup(release.set)
        times = []
        def collect(event):
            fixture.events.append(event)
            payload = event['payload']
            if payload['stage'] == 'catalog':
                times.append((time.monotonic(), payload.copy()))
                if len(times) == 4:
                    reached.set()
        service.set_event_sink(collect)
        def slow_extract(game, root, rarity, progress, **kwargs):
            progress('catalog', 3, 3379, unit='files')
            if not release.wait(5):
                raise RuntimeError('test did not observe continued progress')
            return fixture.make_cache()
        service.extractor = slow_extract
        job = service.start()
        try:
            self.assertTrue(reached.wait(4))
        finally:
            release.set()
        service.wait()
        self.assertEqual(service.snapshot(**job)['job']['state'], 'succeeded')
        self.assertEqual([(r['done'], r['total']) for _,r in times[:4]], [(3,3379)]*4)
        self.assertLessEqual(max(b[0]-a[0] for a,b in zip(times[:3],times[1:4])),1)
        events=[e['payload'] for e in fixture.events]
        self.assertEqual(events[-1]['event_kind'],'terminal')
        self.assertEqual(sorted({e['sequence'] for e in events}),[e['sequence'] for e in events])


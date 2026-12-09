"""F2 explicit recognition-cache jobs. Does not enumerate/capture game windows."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
import json
import os
import re
from pathlib import Path
from threading import Event, RLock, Thread
from uuid import uuid4

from core.asset_preparation_cache import cache_counts, digest, game_identity, validated_cache
from core.recognition_asset_extract import AssetExtractFailed, extract, find_game_dir
from core.recognition_synth import SynthUnavailable
from core.scanner_session import ScannerError
from core.native_recognition_catalog import unknown_native_status


class OperationGate:
    """One atomic owner for scanning, preparation and game-folder changes."""
    def __init__(self):
        self._lock = RLock()
        self._owner = None

    def acquire(self, kind, token):
        with self._lock:
            if self._owner:
                code = 'scanner_busy' if self._owner[0] == 'scanner' else 'asset_prepare_busy'
                raise ScannerError(code, 'another scanner or asset preparation operation is active')
            self._owner = (kind, token)

    def release(self, token):
        with self._lock:
            if self._owner and self._owner[1] == token:
                self._owner = None

    def owner(self):
        with self._lock:
            return self._owner[0] if self._owner else None


class PreparationGuardedScanner:
    """Composition keeps existing scanner lifecycle/DTO bytes unchanged."""
    def __init__(self, scanner, gate):
        self._scanner, self._gate = scanner, gate
        self._sink = lambda _event: None
        self._token = None
        scanner.set_event_sink(self._event)

    def __getattr__(self, name):
        return getattr(self._scanner, name)

    def set_event_sink(self, sink):
        self._sink = sink

    def _event(self, event):
        if event.get('payload', {}).get('event_kind') == 'terminal':
            token, self._token = self._token, None
            self._gate.release(token)
        self._sink(event)

    def start(self, *args, **kwargs):
        token = uuid4().hex
        self._gate.acquire('scanner', token)
        self._token = token
        try:
            return self._scanner.start(*args, **kwargs)
        except BaseException:
            self._gate.release(token)
            if self._token == token:
                self._token = None
            raise


def _atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name('.' + path.name + '.' + uuid4().hex + '.tmp')
    try:
        with temporary.open('w', encoding='utf-8', newline='\n') as handle:
            json.dump(value, handle, ensure_ascii=False, sort_keys=True, allow_nan=False)
            handle.write('\n')
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


class AssetPreparationService:
    def __init__(self, *, storage_root, cache_root, rarity_path, gate,
                 game_finder=find_game_dir, extractor=extract, snapshot_path=None,
                 native_builder=None, catalog_changed=None, plana_assets=None, display_art=None, inventory_titles=None,
                 synth_root=None):
        self.storage_root, self.cache_root = Path(storage_root), Path(cache_root)
        # R-90 ②: where the item lists' synthetic cards are built after extraction (None: left to the first scan).
        self.synth_root = Path(synth_root) if synth_root else None
        self.rarity_path, self.gate = Path(rarity_path), gate
        self.find_game, self.extractor = game_finder, extractor
        self.snapshot_path = Path(snapshot_path) if snapshot_path else None
        self.native_builder = native_builder
        self.catalog_changed = catalog_changed or (lambda: None)
        self.plana_assets = plana_assets
        self.display_art = display_art
        self.inventory_titles = inventory_titles
        self.settings = self.storage_root/'asset-preparation.json'
        self.last_path = self.storage_root/'asset-preparation-result.json'
        self._lock = RLock()
        self._executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix='asset-prepare')
        self._sink = lambda _event: None
        self._job = None
        self._generation = 0
        self._future = None
        self._cancel = Event()
        self._closed = False
        # Gate 25-d B1: (generation, taken during a job, value) of the last status file check and recognition check.
        self._status_memo = None
        self._recognition_memo = None

    def set_event_sink(self, sink):
        with self._lock:
            self._sink = sink

    @staticmethod
    def _read(path):
        try:
            value = json.loads(path.read_text(encoding='utf-8'))
            return value if isinstance(value, dict) else {}
        except (OSError, ValueError):
            return {}

    def _game(self):
        path = self._read(self.settings).get('game_dir')
        if isinstance(path, str) and path:
            return game_identity(Path(path), 'user')
        try:
            found = self.find_game()
        except (OSError, ValueError):
            found = None
        return game_identity(Path(found) if found else None, 'auto' if found else 'none')

    def selected_game_path(self):
        """Cheap installed-path selection for display-asset status, without hashing the catalog."""
        path=self._read(self.settings).get('game_dir')
        if isinstance(path,str) and path:return Path(path)
        try:return self.find_game()
        except (OSError,ValueError):return None

    def _cache(self, game):
        empty = {'state': 'missing', 'catalog_sha256': None, 'bundle_revision': None,
                 'icons': 0, 'sprites': 0, 'fonts': 0, 'failed': None}
        if not game['valid']:
            return {**empty, 'state': 'unknown'}, None
        target = self.cache_root/game['catalog_sha256'][:16]
        cache = validated_cache(target, game['catalog_sha256'], self.rarity_path, game['bundle_revision'])
        if cache:
            counts = cache_counts(cache.manifest)
            return {'state': 'partial' if counts['failed'] else 'ready',
                    'catalog_sha256': game['catalog_sha256'], 'bundle_revision': game['bundle_revision'], **counts}, cache
        if target.exists():
            manifest = self._read(target/'manifest.json')
            stale = (manifest.get('catalog_sha256') == game['catalog_sha256']
                     and (manifest.get('bundle_revision') != game['bundle_revision']
                          or manifest.get('rarity_sha256') != self._rarity_sha()))
            return {**empty, 'state': 'stale' if stale else 'invalid'}, None
        try:
            previous = any(p.is_dir() and not p.name.startswith('.') for p in self.cache_root.iterdir())
        except OSError:
            previous = False
        return {**empty, 'state': 'stale' if previous else 'missing'}, None

    def _rarity_sha(self):
        try:
            return digest(self.rarity_path)
        except OSError:
            return None

    def _metadata(self, game):
        value = self._read(self.snapshot_path) if self.snapshot_path else {}
        try:
            revision = value.get('pins', {}).get('steam', {}).get('bundleRevision')
            snapshot_sha = digest(self.snapshot_path) if value else None
        except (OSError, AttributeError, TypeError):
            value, revision, snapshot_sha = {}, None, None
        if not isinstance(revision, str) or not revision.isascii() or not revision.isdigit():
            revision = None
        version = value.get('dataVersionId')
        if not isinstance(version, str) or not re.fullmatch(r'(jp|steam)-[a-z0-9][a-z0-9._-]*', version):
            version = None
        matches = revision == game['bundle_revision'] if revision and game['valid'] else None
        return {'data_version_id': version,
                'data_snapshot_sha256': snapshot_sha,
                'steam_bundle_revision': revision, 'steam_matches_snapshot': matches,
                'jp_update_required': None}

    def status(self):
        # Gate 25-d B1 (MMC, CM 2026-12-08 23:15): while a job runs, the file parts are the check taken before it
        # started (see _memo); busy, scanner_busy, job and last_result stay live and the key order stays.
        with self._lock:
            generation, active, files = self._memo('_status_memo')
        if files is None:
            game = self._game()
            cache, prepared = self._cache(game)
            native = (self.native_builder.status(prepared) if self.native_builder is not None
                      else unknown_native_status())
            files = {'game_dir': game, 'cache': cache, 'native': native, 'metadata': self._metadata(game)}
            if self.plana_assets is not None and self.plana_assets.enabled():
                files['plana'] = self.plana_assets.status()
            if self.display_art is not None:
                files['ui_images'] = self.display_art.status(game)
            with self._lock:
                self._remember('_status_memo', generation, active, files)
        with self._lock:
            job = deepcopy(self._job)
        owner = self.gate.owner()
        result = {'game_dir': files['game_dir'], 'cache': files['cache'], 'native': files['native'],
                  'busy': owner == 'prepare', 'scanner_busy': owner == 'scanner', 'job': job,
                  'last_result': self._last_result(), 'metadata': files['metadata']}
        result.update((key, files[key]) for key in ('plana', 'ui_images') if key in files)
        return result

    def _memo(self, slot):
        """Gate 25-d B1: (generation, job active, value to reuse or None). Call under self._lock.

        While a job is running or cancelling, a status check answers with the check taken after the previous job
        ended and before this one started, or with this job's first check when none was taken in between, instead
        of reading the files the job is writing beside it (12-08 21:03: one status during preparation took over
        10 s and the student list queued behind it). No scan can start during a job (the gate), and once the job is
        terminal the next check reads the files again.
        """
        active = self._job is not None and self._job['state'] in ('running', 'cancelling')
        memo = getattr(self, slot)
        if active and memo is not None and memo[:2] in ((self._generation - 1, False), (self._generation, True)):
            return self._generation, active, deepcopy(memo[2])
        return self._generation, active, None

    def _remember(self, slot, generation, active, value):
        """Keep value as slot's last check unless a job started while it was taken. Call under self._lock."""
        if self._generation == generation:
            setattr(self, slot, (generation, active, deepcopy(value)))

    def _last_result(self):
        value = self._read(self.last_path)
        keys = {'job_id','generation','sequence','state','stage','done','total','unit',
                'created','available','reused','failed','reason_codes'}
        if set(value) not in (keys, keys | {'scope'}) or value.get('state') not in {'succeeded','partial','failed','cancelled'}:
            return None
        if 'scope' in value and (value['scope'] != 'plana' or value.get('unit') != 'files'
                                 or value.get('state') == 'partial'):
            return None
        if (not isinstance(value['job_id'], str) or not re.fullmatch(r'[0-9a-f]{32}', value['job_id'])
                or value['stage'] != 'complete' or value['unit'] not in {'bundles', 'files'}):
            return None
        for key in ('generation','sequence','done','available','total','created','reused','failed'):
            number = value[key]
            if number is None and key in {'total','created','reused','failed'}:
                continue
            if type(number) is not int or number < (1 if key in {'generation','sequence'} else 0):
                return None
        if 'scope' in value and (value['total'] != 2 or value['done'] > 2
                or value['available'] not in (0, 2)
                or any(value[k] not in (None, 0, 2) for k in ('created', 'reused', 'failed'))):
            return None
        allowed = {'assets_missing','native_assets_missing','cancelled','asset_cache_invalid','asset_extract_failed','result_not_saved',
                   'plana_assets_missing','plana_pin_mismatch','ui_assets_missing'}
        if not isinstance(value['reason_codes'],list) or any(not isinstance(r,str) or r not in allowed for r in value['reason_codes']):
            return None
        return value

    def set_game_dir(self, path):
        token = uuid4().hex
        self.gate.acquire('prepare', token)
        try:
            if path is not None:
                path = str(Path(path).expanduser().resolve())
                game = game_identity(Path(path), 'user')
                if not game['valid']:
                    raise ScannerError('invalid_game_dir', 'game folder is invalid', details={'reason': game['reason']})
            _atomic_json(self.settings, {'schema_version': 1, 'game_dir': path})
        finally:
            self.gate.release(token)
        return self.status()

    def prepared_assets(self):
        _, cache = self._cache(self._game())
        if cache is None:
            raise SynthUnavailable('recognition assets are not prepared')
        return cache

    def recognition_status(self):
        """Use the same catalog selection as native scans, without loading decoders. While a job runs, the check
        taken before it, a refusal included (gate 25-d B1, see _memo)."""
        with self._lock:
            generation, active, memo = self._memo('_recognition_memo')
        if memo is None:
            try:
                _, status = self._inspect_scanner_catalog()
            except ScannerError as error:
                with self._lock:
                    self._remember('_recognition_memo', generation, active,
                                   ('refused', error.code, error.message, error.details))
                raise
            with self._lock:
                self._remember('_recognition_memo', generation, active, ('status', status))
            return status
        if memo[0] == 'refused':
            raise ScannerError(memo[1], memo[2], details=memo[3])
        return memo[1]

    def scanner_catalog_root(self):
        root, status = self._inspect_scanner_catalog()
        if status['ready']:
            return root
        raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')

    def _inspect_scanner_catalog(self):
        """Select a fresh bundle, local generation, or separate development catalog."""
        from core.recognition_assets import RecognitionAssetCatalog
        fallback = RecognitionAssetCatalog(game_finder=self.selected_game_path)
        if self.native_builder is not None:
            bundled = self.native_builder.inspect_bundled()
            bundled_root = self.native_builder.bundled_root
            if bundled is not None and bundled[0]['ready']:
                return bundled_root, bundled[0]
            _, assets = self._cache(self._game())
            if assets is not None:
                try:
                    native = self.native_builder.current(assets)
                    if native.status['state'] == 'ready':
                        # current() freshly checked the bytes and the installed game's portrait index.
                        if self.native_builder.game_finder == self.selected_game_path:
                            status = native.scanner_verification
                        else:
                            status = RecognitionAssetCatalog(native.root, game_finder=self.selected_game_path).verify()
                        if status['ready']:
                            return native.root, status
                except (OSError, ValueError, KeyError, TypeError, ScannerError):
                    pass
            # An explicit development root may be distinct. The rejected bundle
            # itself must never be selected a second time by the looser checker.
            if fallback.root.resolve() == bundled_root.resolve() or (
                    fallback.root.is_dir() and bundled_root.is_dir() and fallback.root.samefile(bundled_root)):
                if bundled is not None:
                    return bundled_root, bundled[0]
                raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')
        try:
            return fallback.root, fallback.verify()
        except (OSError, ValueError, ScannerError):
            pass
        raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')

    def start(self, *, scope=None, resolution=None):
        if scope == 'inventory_titles':
            from core.inventory_title_resolution import dimensions
            size = dimensions(resolution, preparation=True)
        elif scope not in (None, 'plana') or resolution is not None:
            raise ScannerError('invalid_payload', 'unsupported scope or resolution')
        token = uuid4().hex
        self.gate.acquire('prepare', token)
        try:
            with self._lock:
                if self._closed:
                    raise ScannerError('asset_prepare_unavailable', 'asset preparation service is closed')
                if scope == 'plana' and (self.plana_assets is None or not self.plana_assets.enabled()):
                    raise ScannerError('asset_prepare_unavailable', 'Plana preparation is unavailable')
                if scope == 'inventory_titles' and self.inventory_titles is None:
                    raise ScannerError('asset_prepare_unavailable', 'inventory title preparation is unavailable')
                game = self._game()
                if not game['valid']:
                    raise ScannerError('invalid_game_dir', 'game folder is invalid', details={'reason': game['reason']})
                self._generation += 1
                self._cancel = Event()
                self._job = {'job_id': token, 'generation': self._generation, 'sequence': 0,
                             'state': 'running', 'stage': 'validating', 'done': 0, 'total': None,
                             'unit': 'bundles', 'created': None, 'available': 0, 'reused': None,
                             'failed': None, 'reason_codes': []}
                if scope == 'plana':
                    self._job.update(scope='plana', stage='plana', unit='files', total=2)
                if scope == 'inventory_titles':
                    self._job.update(scope=scope, resolution=dict(resolution), stage='catalog', unit='files', total=4)
                    self._future = self._executor.submit(self._run_inventory_titles,token,game,size)
                else:
                    self._future = self._executor.submit(self._run_plana if scope == 'plana' else self._run, token, game)
                return {'job_id': token, 'generation': self._generation}
        except BaseException:
            self.gate.release(token)
            raise

    def _require(self, job_id, generation):
        if not self._job or self._job['job_id'] != job_id or self._job['generation'] != generation:
            raise ScannerError('asset_prepare_job_not_found', 'asset preparation job was not found')

    def snapshot(self, job_id, generation):
        with self._lock:
            self._require(job_id, generation)
            return {'job': deepcopy(self._job)}

    def cancel(self, job_id, generation):
        with self._lock:
            self._require(job_id, generation)
            active = self._job['state'] in {'running', 'cancelling'}
            if active:
                self._cancel.set()
                self._job['state'] = 'cancelling'
            return {'job_id': job_id, 'generation': generation, 'cancel_requested': active}

    def _progress(self, stage, done, total, *, unit='bundles'):
        if self._cancel.is_set():
            raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
        with self._lock:
            self._job.update(stage=stage, done=done, total=total, unit=unit)
            self._emit('progress')

    def _emit(self, kind, *, advance=True):
        if advance:
            self._job['sequence'] += 1
        self._sink({'protocol': 1, 'type': 'event', 'method': 'assets.prepare.event',
                    'payload': {'event_kind': kind, **deepcopy(self._job)}})

    def _run_inventory_titles(self, token, game, size):
        state, reasons = 'failed', ['asset_extract_failed']
        counts = dict(created=0, available=0, reused=0, failed=0)
        def checkpoint():
            if self._cancel.is_set():
                raise ScannerError('asset_prepare_cancelled','title preparation cancelled')
            if self._game() != game:
                raise ScannerError('asset_cache_invalid','installation changed during title preparation')
        try:
            progress = lambda done: self._progress('catalog',done,4,unit='files')
            progress(0)
            summary, cache = self._cache(game)
            if cache is None:
                code = 'assets_missing' if summary['state'] == 'missing' else 'asset_cache_invalid'
                raise ScannerError(code,'recognition inputs are unavailable')
            created,reused = self.inventory_titles.prepare(cache,size,progress,checkpoint)
            counts.update(created=created, reused=reused, available=4)
            state, reasons = 'succeeded', []
        except ScannerError as exc:
            if exc.code == 'asset_prepare_cancelled':
                state, reasons = 'cancelled', ['cancelled']
            elif exc.code in {'asset_cache_invalid','assets_missing'}:
                reasons = [exc.code]
        except OSError:
            reasons = ['result_not_saved']
        except Exception:
            reasons = ['asset_extract_failed']
        finally:
            self._finish(token,state,counts,reasons)

    def _run_plana(self, token, game):
        """Display assets only: never inspect/extract recognition cache or build native assets."""
        state, counts, reasons = 'failed', {'created': None, 'available': 0, 'reused': None, 'failed': None}, []
        try:
            self._progress('plana', 0, 2, unit='files')
            result = self.plana_assets.prepare(Path(game['path']),
                lambda done, total: self._progress('plana', done, total, unit='files'),
                cancelled=self._cancel.is_set)
            if self._cancel.is_set():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
            if self._game() != game:
                raise ScannerError('asset_cache_invalid', 'client changed during Plana preparation')
            if result['state'] == 'ready' and self.plana_assets.status()['state'] != 'ready':
                raise ScannerError('asset_cache_invalid', 'Plana publication failed validation')
            counts = {key: result[key] for key in ('created', 'available', 'reused', 'failed')}
            if result['state'] == 'ready' and not result['failed']:
                state = 'succeeded'
            else:
                reasons = ['plana_pin_mismatch' if result['state'] == 'pin_mismatch' else 'plana_assets_missing']
        except ScannerError as exc:
            state = 'cancelled' if exc.code == 'asset_prepare_cancelled' or self._cancel.is_set() else 'failed'
            reasons = ['cancelled'] if state == 'cancelled' else [exc.code if exc.code == 'asset_cache_invalid' else 'asset_extract_failed']
        except Exception:
            state, reasons = ('cancelled', ['cancelled']) if self._cancel.is_set() else ('failed', ['asset_extract_failed'])
        finally:
            self._finish(token, state, counts, reasons)

    def _run(self, token, game):
        stopped = Event()
        heartbeat = Thread(target=self._report_liveness, args=(token, stopped),
                           name='asset-prepare-progress', daemon=True)
        heartbeat.start()
        state, counts, reasons = 'failed', {'created': None, 'available': 0, 'reused': None, 'failed': None}, []
        try:
            self._progress('validating', 0, None)
            _, cache = self._cache(game)
            refresh = cache is not None and bool(cache.manifest.get('missing'))
            ready = cache is not None and not refresh
            if refresh:
                cache = None
            if cache is None:
                cache = self.extractor(Path(game['path']), self.cache_root, self.rarity_path,
                                       self._progress, cancelled=self._cancel.is_set, force=refresh)
            if self._cancel.is_set():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
            # Refuse a fake/partial publication before announcing availability.
            checked = validated_cache(cache.root, game['catalog_sha256'], self.rarity_path, game['bundle_revision'])
            if checked is None or self._game() != game:
                raise ScannerError('asset_cache_invalid', 'prepared cache failed identity validation')
            sections = cache_counts(checked.manifest)
            available = sum(sections[k] for k in ('icons','sprites','fonts'))
            reused = available if ready else checked.manifest.get('reused_files', 0)
            counts = {'created': available-reused, 'available': available, 'reused': reused, 'failed': sections['failed']}
            state = 'partial' if sections['failed'] else 'succeeded'
            reasons = ['assets_missing'] if sections['failed'] else []
            self._prepare_list_cards(checked)
            if self.plana_assets is not None and self.plana_assets.enabled():
                plana=self.plana_assets.prepare(Path(game['path']),
                    lambda done,total:self._progress('plana',done,total,unit='files'),cancelled=self._cancel.is_set)
                for key in ('created','available','reused','failed'):counts[key]+=plana[key]
                if plana['failed']:
                    state='partial'
                    reasons.append('plana_pin_mismatch' if plana['state']=='pin_mismatch' else 'plana_assets_missing')
            if self.native_builder is not None and self.native_builder.bundled_status() is None:
                native = self.native_builder.prepare(
                    checked,
                    lambda done, total: self._progress('catalog', done, total, unit='files'),
                    cancelled=self._cancel.is_set,
                )
                if self._game() != game:
                    raise ScannerError('asset_cache_invalid', 'client changed during native preparation')
                self.catalog_changed()
                if native.status['state'] != 'ready':
                    state = 'partial'
                    reasons.append('native_assets_missing')
            if self.display_art is not None:
                try:
                    ui = self.display_art.prepare(
                        game, checked, lambda done,total: self._progress('ui_images',done,total,unit='files'),
                        self._cancel.is_set, self._game)
                except (OSError, KeyError, ValueError):
                    ui = {'state':'invalid'}
                if ui['state'] != 'ready':
                    state = 'partial'
                    reasons.append('ui_assets_missing')
        except ScannerError as exc:
            state = 'cancelled' if exc.code == 'asset_prepare_cancelled' or self._cancel.is_set() else 'failed'
            reasons = ['cancelled'] if state == 'cancelled' else [exc.code if exc.code in {'asset_cache_invalid'} else 'asset_extract_failed']
        except Exception:
            state, reasons = ('cancelled', ['cancelled']) if self._cancel.is_set() else ('failed', ['asset_extract_failed'])
        finally:
            stopped.set()
            heartbeat.join()
            self._finish(token, state, counts, reasons)

    def _prepare_list_cards(self, checked):
        """R-90 ② (CM 12-03 16:45): build the item lists' synthetic cards right after extraction (KR 12-03: 538
        cards, ~3 s, ~17 MB), so a first scan finds them ready. No progress stage of its own (the heartbeat covers
        it). A failure here changes no result: a scan without the cards runs without the synthetic tier and sends
        the tiles it cannot decide to review. Cancelling stops preparation as everywhere else."""
        synth_root = getattr(self, 'synth_root', None)
        if synth_root is None:
            return
        try:
            from core.inventory_catalog import ITEM_SCAN_PROFILES
            from core.recognition_synth import SYNTH_GRID_ENABLED_WINDOWS
            from core.recognition_synth_cache import SynthCache
            rarity = json.loads(Path(checked.rarity_path).read_text(encoding='utf-8'))
        except (OSError, ValueError, AttributeError, ImportError):
            return
        for profile in ITEM_SCAN_PROFILES:
            if self._cancel.is_set():
                raise ScannerError('asset_prepare_cancelled', 'asset preparation was cancelled')
            if profile not in SYNTH_GRID_ENABLED_WINDOWS:
                continue
            try:
                SynthCache(synth_root).templates(checked, rarity, profile=profile, glyph_sizes=()).close()
            except (SynthUnavailable, OSError, ValueError, KeyError, TypeError):
                continue

    def _report_liveness(self, token, stopped):
        previous = None
        while not stopped.wait(0.4):
            with self._lock:
                job = self._job
                if job['job_id'] != token or job['state'] != 'running':
                    return
                if job['sequence'] == previous:
                    # Repeat the actual count while a single long recipe is rendering.
                    self._emit('progress')
                previous = job['sequence']

    def _finish(self, token, state, counts, reasons):
        with self._lock:
            result = deepcopy(self._job)
            result.update(state=state, stage='complete', reason_codes=reasons,
                          sequence=result['sequence'] + 1, **counts)
            try:
                if result.get('scope') != 'inventory_titles':
                    _atomic_json(self.last_path, result)
            except OSError:
                result['reason_codes'].append('result_not_saved')
            # Persist and publish terminal state before releasing the shared gate.
            self._job = result
            self.gate.release(token)
            self._emit('terminal', advance=False)

    def wait(self, timeout=5):
        if self._future:
            self._future.result(timeout=timeout)

    def close(self):
        with self._lock:
            self._closed = True
            self._cancel.set()
        self._executor.shutdown(wait=True)

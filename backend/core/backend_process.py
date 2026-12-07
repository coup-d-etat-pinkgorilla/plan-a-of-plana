from __future__ import annotations

import sys
from threading import RLock


class _LazyScannerService:
    """Keep account/startup requests independent of native template loading."""
    def __init__(self, factory, *, recognition_status=None, target_presence_probe=None, review_factory=None):
        self._factory = factory
        self._review_factory = review_factory
        self._review_only = False
        self._released = False  # R-102: review-only because preparation released a live runtime
        self._recognition_status = recognition_status
        self._target_presence_probe = target_presence_probe
        self._scanner = None
        self._sink = lambda _event: None
        self._closed = False
        self._lock = RLock()

    def set_event_sink(self, sink):
        with self._lock:
            self._sink = sink
            if self._scanner is not None:
                self._scanner.set_event_sink(sink)

    def cancel_inventory_detail(self, session_id, generation, check_id):
        from core.scanner_session import ScannerError
        with self._lock:
            if self._scanner is None:
                raise ScannerError('unresolved_slot_not_found', 'detail request expired')
            return self._scanner.cancel_inventory_detail(session_id, generation, check_id)

    def transport_failed(self):
        # An output error must not initialize a previously unused native scanner.
        with self._lock:
            scanner = self._scanner
        if scanner is not None:
            scanner.transport_failed()

    def close(self):
        with self._lock:
            self._closed = True
            scanner, self._scanner = self._scanner, None
        if scanner is not None:
            scanner.close()

    def invalidate(self):
        """Release the native runtime after preparation changes its catalog.

        R-102 (CM 12-04 00:50): the owner and every scan session stay, so an unsaved review can still
        be fixed, verified and saved; the next call that needs capture binds a runtime built on the
        new catalog to the same owner, as after a cold-start review.
        """
        with self._lock:
            if self._review_only or self._scanner is None:
                return
            self._scanner.release_capture()
            self._review_only = self._released = True

    def recognition_status(self):
        """Verify assets without constructing every native decoder first."""
        with self._lock:
            if self._closed:
                raise RuntimeError('scanner runtime is closed')
            if self._recognition_status is not None:
                return self._recognition_status()
            return self.__getattr__('recognition_status')()

    def targets(self):
        """An absent game needs fresh asset checks, but no decoder construction.

        A present game keeps the original eager initialization before returning
        its target list, so the first real scan does not inherit this cost.
        """
        with self._lock:
            if self._closed:
                raise RuntimeError('scanner runtime is closed')
            if ((self._scanner is None or self._review_only) and self._target_presence_probe is not None
                    and self._recognition_status is not None
                    and self._target_presence_probe() is False):
                status = self._recognition_status()
                from core.student_portrait_pack import CLIENT_CATALOG_MEMBER
                if isinstance(status, dict) and (status.get('ready') is True or (
                        status.get('ready') is False and status.get('missing') == [CLIENT_CATALOG_MEMBER]
                        and status.get('corrupt') == [])):
                    return []
            return self.__getattr__('targets')()

    def pending_students(self, profile_id):
        with self._lock:
            if self._closed:
                raise RuntimeError('scanner runtime is closed')
            if self._scanner is None and self._review_factory is not None:
                scanner = self._review_factory()
                try:
                    scanner.set_event_sink(self._sink)
                except BaseException:
                    scanner.close()
                    raise
                self._scanner = scanner
                self._review_only = True
            return self.__getattr__('pending_students')(profile_id)

    def __getattr__(self, name):
        with self._lock:
            if self._closed:
                raise RuntimeError('scanner runtime is closed')
            # A released owner had live detail reads and identity picks before preparation, so those
            # bind the new runtime too; a cold-start review keeps answering them without one.
            if self._review_only and (name in ('start', 'targets') or (
                    self._released and name in ('read_inventory_detail', 'assign_inventory_identity'))):
                self._factory(session=self._scanner)
                self._review_only = self._released = False
            elif self._scanner is None:
                scanner = self._factory()
                try:
                    scanner.set_event_sink(self._sink)
                except BaseException:
                    scanner.close()
                    raise
                self._scanner = scanner
            return getattr(self._scanner, name)


def build_scanner_service(*args, **kwargs):
    # Kept as a replaceable factory for existing startup diagnostics.
    from core.scanner_runtime import build_scanner_service as build
    return build(*args, **kwargs)


def _has_windows_targets():
    # Metadata only: neither capture nor input is called by the adapter here.
    from core.windows_scanner_adapter import WindowsCaptureInputAdapter
    windows = WindowsCaptureInputAdapter()
    try:
        return bool(windows())
    finally:
        windows.close()


def main() -> None:
    # R-101 (CM 12-04 00:50): per-monitor DPI aware (V2) process-wide before anything reads
    # window geometry, so the scanner measures, captures and clicks in physical pixels at
    # every Windows scale. Never fails the start; the state is reported in scan diagnostics.
    from core.dpi_awareness import enable
    enable()
    sys.stdin.reconfigure(encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    # R-103 (EV risks · CM 12-04 14:00): the app decodes stderr as UTF-8 (backend_process.dart), but a
    # piped stderr used the ANSI code page, so non-ASCII lines arrived broken in its engine log.
    reconfigure = getattr(sys.stderr, "reconfigure", None)
    if reconfigure is not None:
        reconfigure(encoding="utf-8", errors="backslashreplace")
    # A first NumPy native import on a worker can stall while Windows stdin
    # waits for the next JSONL request. Load it on this thread before serving.
    # This opens no game, asset cache, scanner or user repository.
    import numpy  # noqa: F401

    # Serve correlated progress before any large copy or runtime data binding.
    from core.user_state_migration import ensure_default_user_root
    from core.user_state_startup import MigrationStartupProtocol
    from core.stdio_server import serve
    serve(protocol=MigrationStartupProtocol(_build_application, ensure_default_user_root),
          independent_account_reads=True)


def _build_application():
    from core.application_protocol_v1 import ApplicationProtocolV1
    from core.asset_preparation import AssetPreparationService, OperationGate, PreparationGuardedScanner
    from core.runtime_paths import BACKEND_DIR, resolve_repository_root, resolve_extracted_asset_root, resolve_recognition_asset_dir
    from core.native_recognition_catalog import NativeCatalogBuilder
    from core.backend_warmup import warm_backend_data
    from core.plana_assets import PlanaAssetsService
    from core.ui_art_generation import DisplayArt
    from core.inventory_title_resolution import InventoryTitleSets
    from core.user_state_migration import user_root
    from core.runtime_paths import resolve_plana_cache_root, resolve_synth_cache_root
    storage_root = resolve_repository_root()
    # The first normal probe acknowledges ready planning/catalog caches. This
    # factory runs only after migration; native scanner creation remains lazy.
    warm_backend_data()
    from core.tutorial_runtime import build_tutorial_application
    def real_application():
        gate = OperationGate()
        preparation = AssetPreparationService(
            storage_root=storage_root, cache_root=resolve_extracted_asset_root(), gate=gate,
            rarity_path=BACKEND_DIR/'assets/recognition/spec/item-rarity-v1.json',
            snapshot_path=BACKEND_DIR.parent/'.ba_planner_data_snapshot.json',
            display_art=DisplayArt(user_root()),
            inventory_titles=InventoryTitleSets(user_root(),BACKEND_DIR/'assets/recognition'),
            synth_root=resolve_synth_cache_root(),
        )
        preparation.native_builder = NativeCatalogBuilder(
            BACKEND_DIR/'assets/recognition/v1', resolve_extracted_asset_root()/'.native-v1',
            bundled_root=resolve_recognition_asset_dir(), game_finder=preparation.selected_game_path)
        def review_service():
            from core.scanner_runtime import build_review_service
            return build_review_service(storage_root, preparation.recognition_status)
        scanner = _LazyScannerService(lambda **options: build_scanner_service(
            storage_root, prepared_assets_loader=preparation.prepared_assets,
            recognition_asset_root=preparation.scanner_catalog_root(), game_finder=preparation.selected_game_path,
            inventory_titles=preparation.inventory_titles, **options),
            review_factory=review_service,
            recognition_status=preparation.recognition_status,
            target_presence_probe=_has_windows_targets)
        preparation.catalog_changed = scanner.invalidate
        # R-44: no baked bundle ships; preparation makes the motion bundle from the installed client.
        plana=PlanaAssetsService(resolve_plana_cache_root(),game_finder=preparation.selected_game_path)
        preparation.plana_assets=plana
        return ApplicationProtocolV1(
            storage_root=storage_root,
            scanner_service=PreparationGuardedScanner(scanner, gate),
            preparation_service=preparation,
            plana_service=plana,
            report_log_dir=user_root()/'logs',  # R-103: the app's engine logs ride in report ZIPs
        )
    protocol = build_tutorial_application(storage_root=storage_root, real_factory=real_application)
    if getattr(protocol, 'startup_blocked', False):
        print('Tutorial cleanup blocked; original accounts preserved.', file=sys.stderr, flush=True)
    return protocol


if __name__ == "__main__":
    main()

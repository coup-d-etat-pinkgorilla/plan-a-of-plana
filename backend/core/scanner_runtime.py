from __future__ import annotations

from pathlib import Path

from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_answer_samples import RecognitionAnswerSampleStore
from core.repository_store import JsonRepository
from core.student_matcher_adapter import (
    EquipmentMenuCaptureAdapter, StudentMatcherAdapter,
    WeaponMenuCaptureAdapter, StatMenuCaptureAdapter, LevelMenuCaptureAdapter, StarMenuCaptureAdapter, SkillMenuCaptureAdapter,
)
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from core.scanner_session import ScannerSessionService
from core.student_candidate_validation import StudentCandidateValidator
from core.student_panel_recovery import StudentPanelRecovery
from core.student_identity_recovery import StudentEntryRecovery
from core.student_form_recovery import StudentFormRecovery
from core.inventory_detail_recovery import InventoryDetailRecognizer, InventoryDetailRecovery
from core.inventory_navigation import InventoryNavigation
from core.tactical_lobby_scanner import TacticalLobbyMatcherAdapter
from core.tactical_v2 import TacticalV2Store
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from core.recognition_synth_provider import SynthProvider
from core.runtime_paths import BACKEND_DIR, resolve_extracted_asset_root, resolve_synth_cache_root


def inventory_revision_guard(game_finder):
    from core.asset_preparation_cache import game_identity
    from core.scanner_session import ScannerError

    def installed():
        state = game_identity(game_finder(), 'selected')
        return (state['catalog_sha256'], state['bundle_revision']) if state['valid'] else None

    original = installed()

    def check():
        if original is None or installed() != original:
            raise ScannerError('asset_manifest_invalid', 'inventory inputs require revalidation')
    return check


def build_review_service(storage_root, asset_status):
    repository = JsonRepository(storage_root)
    def unavailable(*args, **kwargs):
        from core.scanner_session import ScannerError
        raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')
    return ScannerSessionService(repository=repository, student_validator=StudentCandidateValidator(repository),
                                 target_provider=unavailable, student_matcher=unavailable, inventory_matcher=unavailable,
                                 asset_status=asset_status)


def build_scanner_service(storage_root: Path, *, prepared_assets_loader=None,
                          recognition_asset_root=None, game_finder=None, session=None, inventory_titles=None) -> ScannerSessionService:
    catalog = RecognitionAssetCatalog(recognition_asset_root, game_finder=game_finder)
    if not catalog.verify()['ready']:
        from core.scanner_session import ScannerError
        raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')
    windows = WindowsCaptureInputAdapter()
    repository = JsonRepository(storage_root)
    answer_samples = RecognitionAnswerSampleStore(storage_root)
    tactical = TacticalV2Store(storage_root, repository)
    panels = StudentPanelRecovery(windows, catalog)
    from core.student_portrait_pack import default_pack_root
    student_matcher = WeaponUnlockStudentMatcher(
        windows, catalog, equipment_menu=EquipmentMenuCaptureAdapter(windows, catalog, recovery=panels),
        weapon_menu=WeaponMenuCaptureAdapter(windows, catalog, recovery=panels),
        stat_menu=StatMenuCaptureAdapter(windows, catalog, recovery=panels),
        level_menu=LevelMenuCaptureAdapter(windows, catalog, recovery=panels),
        star_menu=StarMenuCaptureAdapter(windows, catalog, recovery=panels),
        skill_menu=SkillMenuCaptureAdapter(windows, catalog, recovery=panels),
        answer_samples=answer_samples,
        portrait_pack_root=default_pack_root(catalog.root),
        entry_recovery=StudentEntryRecovery(windows, catalog, panels),
        form_recovery=StudentFormRecovery(windows, catalog.region_for_purpose('student', 'student-identity-regions')),
    )
    title_loader = None if inventory_titles is None else lambda size: inventory_titles.load(prepared_assets_loader,size)
    inventory_detail = InventoryDetailRecognizer(catalog,title_loader=title_loader)
    inventory_matcher = LongImageInventoryMatcherAdapter(
        windows, catalog, answer_samples=answer_samples,
        detail_recovery=InventoryDetailRecovery(windows,inventory_detail),
        navigation=InventoryNavigation(windows,catalog,inventory_detail),
        # C5e-6c: synthetic tier from the user's own client (D24); unavailable -> scans continue without it.
        synth_provider=SynthProvider(resolve_extracted_asset_root(), resolve_synth_cache_root(),
                                     BACKEND_DIR / "assets" / "recognition" / "spec" / "item-rarity-v1.json",
                                     assets_loader=prepared_assets_loader),
    )

    from core.inventory_quantity_reader.provider import QuantityReaderProvider
    inventory_matcher.quantity_reader = QuantityReaderProvider(
        inventory_matcher.synth_provider.quantity_font,
        session_factory=inventory_matcher.synth_provider.quantity_font_session)

    def train_answer(
        scan_kind: str, profile_id: str, candidate_id: str,
        specimen: dict, payload: dict, _reason: str, _approve: bool,
        confirmed_fields: tuple[str, ...],
    ) -> int:
        matcher = student_matcher if scan_kind == "student" else inventory_matcher
        if scan_kind == "student":
            return matcher.train_user_answer(profile_id, candidate_id, specimen, payload, confirmed_fields)
        return matcher.train_user_answer(profile_id, candidate_id, specimen, payload)

    def assign_inventory_identity(
        profile_id, source_size, item_id, crop, candidate_id, observed_slot, persist,
    ):
        return inventory_matcher.assign_user_identity(
            profile_id, source_size, item_id, crop, candidate_id, observed_slot, persist,
        )

    def close_resources():
        close_portraits = getattr(getattr(student_matcher, 'matcher', None), 'close', None)
        if close_portraits is not None:
            close_portraits()
        student_matcher.potential_recognizer.close()
        student_matcher.level_recognizer.close()
        student_matcher.star_recognizer.close()
        student_matcher.skill_recognizer.close()
        student_matcher.equipment_controls.close()
        student_matcher.identity_recognizer.close()
        student_matcher.entry_recovery.close()
        inventory_matcher.detail_recovery.recognizer.close()
        inventory_matcher.navigation.close()
        inventory_matcher.quantity_reader.close()
        panels.close()
        windows.close()

    check_inventory_revision = inventory_revision_guard(game_finder) if game_finder is not None else None

    def inventory_preflight(target):
        if check_inventory_revision is not None:
            check_inventory_revision()
        if inventory_titles is not None:
            inventory_detail.prepare_title_size(windows.client_size(target))

    bindings = dict(
        target_provider=windows,
        student_matcher=student_matcher,
        inventory_matcher=inventory_matcher,
        tactical_lobby_matcher=TacticalLobbyMatcherAdapter(windows, catalog),
        tactical_lobby_committer=lambda profile_id, payload, revision, key: tactical.commit_lobby(
            profile_id, payload, "", "", [], revision, key
        ),
        asset_status=catalog.verify,
        candidate_review_hook=train_answer,
        inventory_identity_assignment_hook=assign_inventory_identity,
        resource_close_hook=close_resources,
        report_context=windows.report_context,
        inventory_preflight=inventory_preflight,
    )
    if session is None:
        return ScannerSessionService(repository=repository, student_validator=StudentCandidateValidator(repository), **bindings)
    session.bind_capture(**bindings)
    return session

from __future__ import annotations

"""Compatibility facade for scanner matcher imports.

C6 moved implementations into direction-specific modules. Keep this module for one
compatibility version so existing tools and callers receive the same class objects.
"""

from core.recognition_image_ops import image_similarity
from core.scanner_ports import CapturePort, ClickCapturePort
from core.scanner_matching import (
    Match,
    TemplateMatcher,
    image_has_visible_content,
    ratio_crop,
)
from core.slot_count_matcher import CountMatch, SlotCountMatcher
from core.student_matcher_adapter import (
    EquipmentMenuCaptureAdapter,
    LevelMenuCaptureAdapter,
    SkillMenuCaptureAdapter,
    StarMenuCaptureAdapter,
    StatMenuCaptureAdapter,
    StudentMatcherAdapter,
    WeaponMenuCaptureAdapter,
    _CollectedProgress,
    _StudentWalker,
)
from core.inventory_matcher_adapter import (
    DETAIL_RECOVERABLE_CODES,
    LEGACY_INVENTORY_EVIDENCE_SOURCES,
    InventoryMatcherAdapter,
    _InventoryScan,
    _SlotReading,
    canonical_inventory_evidence,
)

"""Prepare read-only planning data before the first normal startup response.

Called only by the application factory after user-data migration has published
its destination. No profiles, game discovery, extraction or scanner is opened.
The underlying table/metadata caches are process-local and already immutable.
"""
from functools import lru_cache


@lru_cache(maxsize=1)
def warm_backend_data() -> dict[str, int]:
    from core import student_meta
    from core.inventory_catalog import catalog_payload, planning_aliases
    from core.planning_calc import (
        _load_reference_tables, _equipment_level_cumulative_maps,
        _equipment_tier_level_full_costs, _equipment_tier_up_costs,
        _weapon_level_cumulative_maps,
    )

    students = student_meta.all_ids()
    for student_id in students:
        student_meta.get(student_id)
    inventory = catalog_payload()
    planning_aliases()
    _load_reference_tables()
    _equipment_level_cumulative_maps()
    _equipment_tier_level_full_costs()
    _equipment_tier_up_costs()
    _weapon_level_cumulative_maps()
    return {'students': len(students), 'inventory': len(inventory)}

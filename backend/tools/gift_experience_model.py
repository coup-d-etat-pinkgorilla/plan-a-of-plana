"""Validate the approved gift model without changing its expected pair values."""
from __future__ import annotations

import ast
import json
from pathlib import Path, PurePosixPath
import re

from tools.metadata_store_preview import digest

_SHA = re.compile(r'[0-9a-f]{64}\Z')
ROSTER_FILE = 'gift-exp-roster-v1.json'
GIFT_SOURCE_FILE = 'gift-affinity-jp-1.73.0.json'
ROSTER_SHA256 = '8bba859270c13b2dbbde32738747bff7f3d0d6f0853b74827ffcbeb690c3b2be'


def jp175_students(catalog):
    from core.jp_roster_gifts import load_supplement
    supplement = load_supplement()
    students = supplement['students']
    present = students.keys() & catalog.students.keys()
    if not present:
        return {}
    if present != students.keys():
        raise ValueError('gift model student identities differ')
    for sid in present:
        if digest(catalog.gift_affinities.get(sid)) != students[sid]['tags_sha256']:
            raise ValueError('JP gift affinity differs: ' + sid)
    return students


def reviewed_roster_extension(frozen, catalog, reader, crosswalk, academy_rows):
    """Select the reviewed additions only for the matching catalog and source rows."""
    if not isinstance(frozen.get('affinities'), dict):
        raise ValueError('gift model student identities differ')
    if set(frozen['affinities']) == set(catalog.students):
        return None
    path = Path(__file__).resolve().parents[1] / 'data/metadata/v1' / ROSTER_FILE
    extension = json.loads(path.read_bytes())
    if digest(extension) != ROSTER_SHA256:
        raise ValueError('unreviewed gift roster extension')
    if frozen['affinities'].keys() | extension['students'].keys() != catalog.students.keys() - jp175_students(catalog).keys():
        raise ValueError('gift model student identities differ')
    source = extension['source']
    extract = reader.extracts[source['server'], 'gift-affinity']
    if (extract['version_id'] != source['versionId'] or
            extract['files'].get(GIFT_SOURCE_FILE) != source['giftSourceSha256']):
        raise ValueError('gift roster extension source differs')
    for sid, student in extension['students'].items():
        number = student['characterId']
        if (crosswalk['students'].get(sid, {}).get('row_id') != number or
                academy_rows.get(number, {}).get('rowSha') != student['academyRowSha256']):
            raise ValueError('gift roster extension character binding differs: ' + sid)
    return extension


def source_model_sha256(path):
    module = ast.parse(Path(path).read_text(encoding='utf-8-sig'))
    markers = {}
    for node in module.body:
        if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
            if node.target.id in {'GIFT_MODEL_VERSION', 'GIFT_MODEL_SHA256'}:
                if node.target.id in markers:
                    raise ValueError('duplicate generated gift model marker')
                markers[node.target.id] = ast.literal_eval(node.value)
    if not markers:
        return None
    if (set(markers) != {'GIFT_MODEL_VERSION', 'GIFT_MODEL_SHA256'}
            or type(markers['GIFT_MODEL_VERSION']) is not int or markers['GIFT_MODEL_VERSION'] != 2
            or not isinstance(markers['GIFT_MODEL_SHA256'], str)
            or not _SHA.fullmatch(markers['GIFT_MODEL_SHA256'])):
        raise ValueError('invalid generated gift model marker')
    return markers['GIFT_MODEL_SHA256']


def authorize_model(frozen, previous_sha256, allow_migration):
    """Require a one-time explicit opt-in for the legacy-to-v2 transition."""
    if type(allow_migration) is not bool:
        raise ValueError('gift model migration flag must be boolean')
    if frozen.get('schemaVersion') != 2:
        if allow_migration:
            raise ValueError('gift model migration requires schemaVersion 2')
        if previous_sha256 is not None:
            raise ValueError('cannot downgrade an approved v2 gift model to a legacy snapshot')
        return False
    model_sha = digest(frozen)
    if previous_sha256 is None:
        if not allow_migration:
            raise ValueError('v1 to v2 requires --allow-gift-model-v2-migration')
        return True
    if previous_sha256 != model_sha:
        raise ValueError('generated gift model differs from the approved v2 snapshot')
    if allow_migration:
        raise ValueError('gift model migration flag is only for the one-time v1 transition')
    return False


def validate_model(frozen, catalog, gifts, numeric_to_name, *, roster_extension=None):
    """Compare all computed pairs to the immutable CM-approved expected pairs."""
    if type(frozen.get('schemaVersion')) is not int or frozen['schemaVersion'] != 2:
        raise ValueError('gift experience model schemaVersion 2 is required')
    if not str(frozen.get('decision', '')).startswith('D-M3-EXP-2 /'):
        raise ValueError('approved gift model decision is missing')
    numbers = frozen.get('commonFavorItemTags')
    if (not isinstance(numbers, list) or any(type(n) is not int for n in numbers)
            or numbers != [108, 109, 513]):
        raise ValueError('approved common gift tags differ')
    if any(n not in numeric_to_name for n in numbers):
        raise ValueError('common gift tag is not in the reviewed source enum')
    common = [numeric_to_name[n] for n in numbers]
    if frozen.get('commonFavorItemTagNames') != common:
        raise ValueError('common gift tag names differ from the reviewed enum')
    identities = {str(gid) for gid in gifts}
    bases = frozen.get('gifts')
    if not isinstance(bases, dict) or set(bases) != identities:
        raise ValueError('gift model base identities differ')
    for gid, gift in gifts.items():
        exp = bases[str(gid)].get('exp_value')
        if type(exp) is not int or exp <= 0 or exp != gift['exp_value']:
            raise ValueError('gift model must retain all 52 approved base experience values')
    affinities = frozen.get('affinities')
    additions = {}
    if roster_extension is not None:
        if digest(roster_extension) != ROSTER_SHA256 or roster_extension['baseModelSha256'] != digest(frozen):
            raise ValueError('gift roster extension does not match the reviewed base and additions')
        additions = roster_extension['students']
    jp_students = jp175_students(catalog)
    if (not isinstance(affinities, dict) or affinities.keys() & additions.keys() or
            affinities.keys() | additions.keys() != catalog.students.keys() - jp_students.keys()):
        raise ValueError('gift model student identities differ')
    changed = 0
    count = 0
    for sid in affinities.keys() | additions.keys():
        historical = sid in affinities
        rows = affinities[sid] if historical else additions[sid]['affinities']
        if not isinstance(rows, dict) or set(rows) != identities:
            raise ValueError('gift model pair identities differ: ' + sid)
        affinity = catalog.gift_affinities[sid]
        personal = set(affinity['preferred_tags']) | set(affinity['unique_tags'])
        for gid, gift in gifts.items():
            row = rows[str(gid)]
            if (not isinstance(row, dict) or set(row) != {'multiplier', 'expOne'}
                    or type(row['multiplier']) is not int or not 1 <= row['multiplier'] <= 4
                    or type(row['expOne']) is not int or row['expOne'] <= 0):
                raise ValueError('invalid expected gift model pair')
            tags = set(gift['tags'])
            matches = min(3, len(tags & (personal | set(common))))
            actual = {'multiplier': 1 + matches, 'expOne': gift['exp_value'] * (1 + matches)}
            if row != actual:
                raise ValueError(f'gift model expected pair differs: {sid}/{gid}')
            if historical:
                legacy = 1 + matches if tags & personal else 1
                changed += legacy != row['multiplier']
                count += 1
    transition = frozen.get('migration')
    if (not isinstance(transition, dict) or type(transition.get('fromSchemaVersion')) is not int
            or transition['fromSchemaVersion'] != 1
            or type(transition.get('pairs')) is not int or transition['pairs'] != count
            or type(transition.get('changedPairs')) is not int or transition['changedPairs'] != changed
            or type(transition.get('baseValueChanges')) is not int or transition['baseValueChanges'] != 0
            or transition.get('fromSha256') != frozen.get('sourceFileSha256')
            or not isinstance(transition.get('fromSha256'), str) or not _SHA.fullmatch(transition['fromSha256'])
            or count != 13780 or changed != 4137 or len(gifts) != 52):
        raise ValueError('gift model v1 to v2 must verify 13780 pairs, 4137 changes and zero base changes')
    sources = frozen.get('modelSources')
    if not isinstance(sources, list) or not sources:
        raise ValueError('gift model source provenance is missing')
    for source in sources:
        name = source.get('path') if isinstance(source, dict) else None
        if (not isinstance(name, str) or not name or ':' in name or '\\' in name
                or PurePosixPath(name).is_absolute() or any(p in ('', '.', '..') for p in name.split('/'))
                or source.get('scope') not in ('repository', 'client-store')
                or not isinstance(source.get('sha256'), str) or not _SHA.fullmatch(source['sha256'])):
            raise ValueError('gift model source provenance must use portable scoped paths and hashes')
    jp_pairs = {}
    if jp_students:
        from core.jp_roster_gifts import gift_tags, load_supplement
        for sid in jp_students:
            affinity = catalog.gift_affinities[sid]
            personal = set(affinity['preferred_tags']) | set(affinity['unique_tags'])
            for gid, gift in gifts.items():
                tags = set(gift_tags(sid, gid, gift['tags']))
                multiplier = 1 + min(3, len(tags & (personal | set(common))))
                jp_pairs[f'{sid}/{gid}'] = [multiplier, bool(personal & tags), multiplier * gift['exp_value']]
        if digest(jp_pairs) != load_supplement()['pairs_sha256']:
            raise ValueError('JP gift pairs differ from reviewed source rows')
    additional_pairs = len(additions) * len(gifts)
    return {'schemaVersion': 2, 'model_sha256': digest(frozen),
            'common_numeric_tags': list(numbers), 'common_tags': common,
            'pairs_verified': count + additional_pairs, 'legacy_pair_changes': changed, 'base_value_changes': 0,
            **({'roster_extension': {'sha256': ROSTER_SHA256, 'historical_pairs': count,
                                     'additional_pairs': additional_pairs}} if additions else {}),
            **({'jp175_pairs_verified': len(jp_pairs)} if jp_pairs else {}),
            'model_sources': sources,
            'expectations': 'CM-approved model regression; not 13780 independent game observations'}

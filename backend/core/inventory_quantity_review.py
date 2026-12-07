"""QPV1: review-only quantities, validated independently of repository DTOs."""
from copy import deepcopy
import re

from core.inventory_catalog import CATALOG, canonical_resource_key

KINDS = frozenset({'numeric_candidate', 'abbreviated', 'unreadable', 'unseen_saved'})
PROVENANCES = frozenset({'user_confirmed_candidate', 'user_selected_thousands', 'user_entered_quantity', 'user_confirmed_absence'})
ENTRY_FIELDS = frozenset({'quantity_kind', 'recognized_text', 'thousands_quantity', 'quantity_provenance', 'previous_quantity'})


def integer_text(value):
    return isinstance(value, str) and re.fullmatch(r'0|[1-9][0-9]*', value) is not None


def project(result):
    """Never convert a displayed K value into an approved inventory quantity."""
    text = result.get('text', '')
    if not isinstance(text, str) or not re.fullmatch(r'[x0-9K]*', text) or len(text) > 128:
        text = ''
    numeric = re.fullmatch(r'x?(0|[1-9][0-9]*)', text)
    abbreviated = re.fullmatch(r'x?([1-9][0-9]*)K', text)
    kind = 'numeric_candidate' if numeric else 'abbreviated' if abbreviated else 'unreadable'
    return dict(quantity_kind=kind, recognized_text=text,
                quantity=numeric[1] if numeric else None,
                thousands_quantity=abbreviated[1] + '000' if abbreviated else None)


def compare_numeric_observations(current, collected, detail):
    """A different crop at the same index is a cross-check, never sufficient to replace a value."""
    first, latest = collected['quantity'], current['quantity']
    if first is None or latest is None:
        return current, None
    if first == latest and (detail is None or detail == latest):
        return current, None
    evidence = dict(collected=first, current=latest, detail=detail)
    if detail == latest:
        return current, evidence
    if detail == first:
        return collected, evidence
    return project({}), evidence


def validate_entry(row):
    if 'quantity_kind' not in row:
        if ENTRY_FIELDS.intersection(row):
            raise ValueError('quantity metadata requires quantity_kind')
        return
    if not isinstance(row['quantity_kind'], str) or row['quantity_kind'] not in KINDS or not isinstance(row.get('recognized_text'), str):
        raise ValueError('invalid quantity metadata')
    if row['quantity_kind'] == 'unseen_saved':
        previous = row.get('previous_quantity')
        if (not integer_text(previous) or previous == '0' or row.get('observed_slot') is not None
                or not row.get('item_id') or row.get('key') != row['item_id']
                or row['recognized_text'] != '' or row.get('thousands_quantity') is not None):
            raise ValueError('invalid saved absence observation')
        if 'quantity_provenance' in row or row.get('quantity') is not None:
            if row.get('quantity_provenance') != 'user_confirmed_absence' or row.get('quantity') != '0':
                raise ValueError('absence requires explicit zero confirmation')
        return
    if 'previous_quantity' in row or row.get('quantity_provenance') == 'user_confirmed_absence':
        raise ValueError('absence metadata on observed entry')
    original = project({'text': row['recognized_text']})
    if any(row.get(k) != original[k] for k in ('quantity_kind', 'recognized_text', 'thousands_quantity')):
        raise ValueError('inconsistent original quantity metadata')
    if row.get('quantity') is not None and not integer_text(row['quantity']):
        raise ValueError('quantity must be canonical integer text')
    provenance = row.get('quantity_provenance')
    if 'quantity_provenance' in row and (not isinstance(provenance, str) or provenance not in PROVENANCES):
        raise ValueError('unknown quantity provenance')


def identity(row):
    return canonical_resource_key(row.get('item_id') or row['key'])


def validate_review(original_payload, payload, *, approve):
    originals = {identity(row): row for row in original_payload['entries']}
    seen = set()
    for row in payload['entries']:
        validate_entry(row)
        key = identity(row)
        if key in seen:
            raise ValueError('duplicate inventory identity')
        seen.add(key)
        original = originals.get(key)
        if original is None:
            if 'quantity_kind' in row or any('quantity_kind' in r for r in originals.values()):
                raise ValueError('quantity review cannot introduce an unverified identity')
            continue
        if 'quantity_kind' not in original:
            if 'quantity_kind' in row:
                raise ValueError('cannot add quantity metadata to a legacy row')
            continue
        for field in ('quantity_kind', 'recognized_text', 'thousands_quantity', 'observed_slot', 'key', 'item_id', 'previous_quantity'):
            if row.get(field) != original.get(field):
                raise ValueError('quantity review changed frozen observation')
        provenance = row.get('quantity_provenance')
        if approve and (provenance not in PROVENANCES or not integer_text(row.get('quantity'))):
            raise ValueError('quantity review requires an explicit choice and integer quantity')
        if provenance == 'user_selected_thousands':
            if row['quantity_kind'] != 'abbreviated' or row['quantity'] != original.get('thousands_quantity'):
                raise ValueError('thousands choice does not match the frozen observation')
        if provenance == 'user_confirmed_candidate':
            if row['quantity_kind'] != 'numeric_candidate' or row['quantity'] != original.get('quantity'):
                raise ValueError('confirmed quantity does not match the frozen candidate')


def review_records(payload):
    return [dict(resource_key=identity(row),
                 **({'previous_quantity':row['previous_quantity']} if row['quantity_kind']=='unseen_saved' else {}),
                 **{key: row.get(key) for key in ('quantity_kind', 'recognized_text', 'thousands_quantity', 'quantity_provenance', 'quantity')})
            for row in payload['entries'] if 'quantity_kind' in row]


def validate_records(records, applied_keys):
    if not isinstance(records, list) or not records:
        raise ValueError('quantity reviews must be a nonempty array')
    seen = set()
    for record in records:
        if not isinstance(record, dict):
            raise ValueError('invalid quantity review record')
        expected = {'resource_key', *ENTRY_FIELDS, 'quantity'}
        if record.get('quantity_kind') != 'unseen_saved':
            expected.remove('previous_quantity')
        if set(record) != expected:
            raise ValueError('invalid quantity review record')
        key = record['resource_key']
        if not isinstance(key, str) or key != canonical_resource_key(key) or key not in applied_keys or key in seen:
            raise ValueError('quantity review is outside applied scope')
        seen.add(key)
        row = dict(record, key=key, item_id=key)
        original = (dict(row, quantity=None) if row.get('quantity_kind') == 'unseen_saved'
                    else dict(row, **project({'text': row['recognized_text']})))
        original.pop('quantity_provenance', None)
        validate_review({'entries': [original]}, {'entries': [row]}, approve=True)
    return deepcopy(records)


def unseen_saved_entries(profile, observed, inventory):
    seen = {identity(r) for r in observed}
    saved = {identity(r): r.get('quantity') for r in inventory['entries']}
    for item in CATALOG:
        key = item.item_id
        if item.profile_id != profile or not item.zero_fill_allowed or not key or key in seen:
            continue
        previous = saved.get(key)
        if integer_text(previous) and previous != '0':
            yield dict(key=key, item_id=key, name=item.display_name, profile_id=profile,
                       inventory_scan_profile=profile, observed_slot=None, quantity_kind='unseen_saved',
                       recognized_text='', previous_quantity=previous, quantity=None, thousands_quantity=None)

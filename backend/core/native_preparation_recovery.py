"""Resume immutable recipe groups; only the catalog builder can publish a generation."""
import hashlib
import json
import os
import re
from uuid import uuid4


def _receipt(cache, stamp, member):
    return member(cache, '.recipe-recovery/' + stamp + '.json')


def save_group(cache, stamp, source_key, generation, rows, generated, member):
    target = _receipt(cache, stamp, member)
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_name('.' + uuid4().hex + '.tmp')
    value = dict(stamp=stamp, source_key=source_key, generation=generation,
                 pins=[[row['bytes'], row['sha256']] for row in rows], generated=generated)
    try:
        with temporary.open('x', encoding='utf8') as output:
            json.dump(value, output, separators=(',', ':'))
            output.flush()
            os.fsync(output.fileno())
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)


def reuse_group(cache, destination, stamp, rows, member):
    # The receipt can only point to regular members of a planner-owned generation.
    # Reconstruct every row from the current installation's own requirements.
    try:
        receipt = _receipt(cache, stamp, member)
        if receipt.stat().st_size > 4 << 20:
            return None
        value = json.loads(receipt.read_bytes())
        key, generation = value['source_key'], value['generation']
        if (not re.fullmatch('[0-9a-f]{64}',key) or not re.fullmatch('[0-9a-f]{32}',generation)
                or value['stamp'] != stamp or len(value['pins']) != len(rows)):
            return None
        root = member(cache, key + '/' + generation)
        owner = json.loads(member(root, '.native-owner.json').read_bytes())
        if owner != dict(version=1, kind='ba-planner-native-catalog', source_key=key, generation=generation):
            return None
        generated = set(value['generated'])
        names = {r['path'] for r in rows}
        if not generated <= names or len(generated) != len(value['generated']):
            return None
        entries = []
        checked = set()
        for expected, (size, digest) in zip(rows, value['pins']):
            name = expected['path']
            if name not in generated and not name.endswith('.json'):
                return None
            if name not in generated and (size, digest) != (expected['bytes'], expected['sha256']):
                return None
            if (expected['purpose'] == 'student-synthetic-digit-template' and name.endswith('.png')
                    and digest != expected['sha256']):
                # Free-rendered digits may have a machine-specific output pin.
                # Only the renderer may attest a new one.
                return None
            src = member(root, name, checked)
            if src.stat().st_size != size:
                return None
            data = src.read_bytes()
            if hashlib.sha256(data).hexdigest() != digest:
                return None
            entries.append((dict(expected, bytes=size, sha256=digest), data))
    except (OSError, ValueError, KeyError, TypeError):
        return None
    # All members passed. A failed group leaves no half-restored destination.
    checked = set()
    for row, data in entries:
        out = member(destination, row['path'], checked)
        out.parent.mkdir(parents=True, exist_ok=True)
        with out.open('xb') as stream:
            stream.write(data)
    return [row for row, _ in entries], value['generated']

"""Byte-input, file-output NP0035 producer. Standard library only."""
from array import array
import hashlib
import json
from pathlib import Path
import struct
import tempfile
from time import sleep

from .atlas import geometry
from .clips import FPS, IDLE, clip_list
from .pose import layer_sampler, world_pose
from .skeleton import FormatError, read_skeleton


NP0035_SOURCE_PIN = "4170f08a30b18a9ebb0a7bf8e6ceecfd70a59ca1fa02a978510035df08e419f2"


class BakeCancelled(Exception):
    """The caller requested cancellation before the motion directory was published."""


def encoded(value):
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)
            + "\n").encode("utf-8")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def source_metadata(skel, atlas, source_json):
    if not isinstance(skel, bytes) or not 0 < len(skel) <= 8_000_000:
        raise FormatError("skeleton size or input type")
    if not isinstance(atlas, bytes) or not 0 < len(atlas) <= 1_000_000:
        raise FormatError("atlas size or input type")
    if not isinstance(source_json, bytes) or len(source_json) > 4096:
        raise FormatError("source pin size or input type")
    try:
        source = json.loads(source_json)
    except (UnicodeError, ValueError) as exc:
        raise FormatError("invalid source pin JSON") from exc
    hashes = ('skel_sha256', 'atlas_text_sha256', 'texture_raw_sha256')
    limits = dict(texture_width=16384, texture_height=16384, texture_format=256,
                  texture_raw_bytes=268435456, mip_count=32)
    if not isinstance(source, dict) or set(source) != set(hashes).union(limits):
        raise FormatError("source pin fields")
    for key in hashes:
        value = source[key]
        if not isinstance(value, str) or len(value) != 64 or any(c not in "0123456789abcdef" for c in value):
            raise FormatError("invalid source digest: " + key)
    for key, maximum in limits.items():
        if type(source[key]) is not int or not 1 <= source[key] <= maximum:
            raise FormatError("invalid source field: " + key)
    if (source[hashes[0]], source[hashes[1]]) != (digest(skel), digest(atlas)):
        raise FormatError("skeleton or atlas differs from supplied source pin")
    if digest(encoded(source)) != NP0035_SOURCE_PIN:
        raise FormatError("unsupported NP0035 installed revision")
    return source


def put_uint(buffer, value):
    while value >= 128:
        buffer.append(128 | (value & 127))
        value >>= 7
    buffer.append(value)


def matrix_stream(frames, base):
    out = bytearray()
    previous = [0] * len(frames[0])
    zeros = 0
    for f, frame in enumerate(frames):
        values = (x-y for x,y in zip(frame, base[f])) if base is not None else frame
        for i, value in enumerate(values):
            difference = value - previous[i]
            previous[i] = value
            if not difference:
                zeros += 1
                continue
            if zeros:
                out.append(0)
                put_uint(out, zeros)
                zeros = 0
            if abs(difference) > 2**53:
                raise FormatError("matrix delta exceeds v1 precision")
            put_uint(out, 2*difference+1 if difference > 0 else -2*difference)
    if zeros:
        out.append(0)
        put_uint(out, zeros)
    return out


def file_pin(raw):
    return dict(bytes=len(raw), sha256=digest(raw))


def bake(skel: bytes, atlas: bytes, source_json: bytes, destination: Path, selection="tutorial", should_cancel=None):
    """Publish a new motion directory. A truthy result from should_cancel() raises BakeCancelled."""
    def check_cancel():
        if should_cancel is not None and should_cancel():
            raise BakeCancelled("NP0035 bake cancelled")

    check_cancel()
    source = source_metadata(skel, atlas, source_json)
    skeleton = read_skeleton(skel)
    check_cancel()
    rig = geometry(skeleton, atlas)
    if tuple(rig["atlas"]["page"]["size"]) != (source["texture_width"], source["texture_height"]):
        raise FormatError("atlas differs from source texture size")
    jobs = clip_list(skeleton, selection)
    destination = Path(destination)
    if destination.exists():
        raise FileExistsError(destination)
    blob = bytearray(b"BAPLN1\0\0")
    descriptors = {}
    base = None
    sampled = layer_sampler(skeleton)
    for clip in jobs:
        check_cancel()
        meta = clip.descriptor()
        frames, records = [], []
        previous = None
        for index in range(meta["frame_count"]):
            if index and index % 16 == 0:
                check_cancel()
            world, state = world_pose(skeleton, clip.layers(index/FPS), sampled)
            frames.append(array("q", (round(x*1e9) for bone in world for x in bone)))
            changes = [dict(slot=i, attachment=attachment, rgba=color) for i,(attachment,color) in enumerate(state)
                       if previous is None or previous[i] != (attachment,color)]
            records.append(changes)
            previous = state
        check_cancel()
        matrix = matrix_stream(frames, base if meta["base"] else None)
        if clip.name == IDLE:
            base = frames
        slots = encoded(records)
        chunk = struct.pack("<II", len(matrix), len(slots)) + matrix + slots
        descriptors[clip.id] = dict(meta, bone_count=len(skeleton.bones), offset=len(blob), **file_pin(chunk))
        blob.extend(chunk)
    check_cancel()
    rig_bytes = encoded(rig)
    manifest = dict(format="ba-plana-baked", format_version=1, actor="np0035",
                    matrix_encoding="temporal-zigzag-zero-runs-v1", quantization_scale=10**9,
                    source=source, source_pin_id=digest(encoded(source)), clips=descriptors,
                    source_clips=[c.name for c in jobs if c.variant == "authored"],
                    files={"geometry.json": file_pin(rig_bytes), "clips.bin": file_pin(blob)})
    files = {"geometry.json": rig_bytes, "clips.bin": blob, "manifest.json": encoded(manifest)}
    if sum(map(len, files.values())) > 40_000_000:
        raise FormatError("baked bundle exceeds v1 size limit")
    stage = Path(tempfile.mkdtemp(prefix=".ow-l-", dir=destination.parent))
    try:
        for name, raw in files.items():
            check_cancel()
            (stage / name).write_bytes(raw)
        # A Windows reader can briefly keep a just-written file open.
        for attempt in range(9):
            check_cancel()
            try:
                stage.rename(destination)
                break
            except PermissionError:
                if attempt == 8:
                    raise
                sleep(0.25)
    finally:
        if stage.exists():
            for name in files:
                (stage/name).unlink(missing_ok=True)
            stage.rmdir()
    return manifest

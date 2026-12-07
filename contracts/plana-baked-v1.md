# Plana baked v1 (alpha1.2)

Producer/consumer contract (pending paired frontend gate). The format is independent of Spine: the
application reads baked matrices, mesh weights, final UVs and slot states; it
does not evaluate constraints or original skeleton timelines. Development baking
tools and original skeleton/texture/atlas files are excluded from the bundle.

## Bundle and updates

The data payload lives at `backend/data/plana/v1/` and contains exactly
`manifest.json`, `geometry.json`, `clips.bin`. Texture and original atlas text
are user-installed cache assets, never data ZIP members. Full app and data-only
ZIPs contain the same baked data files. The ordinary data snapshot includes
their bytes/SHA256; changing source pins or baked data changes
`dataSnapshotSha256`, so `latest-data.json` triggers an atomic data update with
the same app version. The canonical client `ba-data.lock` is unchanged.

`manifest.json` is UTF-8 JSON with format `ba-plana-baked`, version1, actor
`np0035`, source pins, geometry/clip file pins, limits and clip descriptors.
Unknown format versions, missing pins, nonfinite values, invalid indices,
overlapping/truncated chunks, trailing bytes and checksum mismatch are errors.
Maximum on-disk bundle size is40,000,000 bytes; standalone ZIP target15,000,000
bytes. Actual full output is measured before delivery. No textures are embedded.

Match keys are the P1 raw skeleton SHA, raw atlas TextAsset SHA, undecoded
Texture2D image-payload SHA, texture width/height/format/raw bytes/mip count.
Catalog/bundle names are provenance only; unrelated catalog changes do not
invalidate an otherwise matching source. A digest of canonical match keys names
the extracted cache generation. PNG SHA is a generated-file integrity pin,
not a substitute for the raw source match keys.

## Geometry

Geometry contains P1 bones, slots and meshes with their IDs. Matrices retain
the P1 order `[a,b,tx,c,d,ty]`, y-up world coordinates; UVs are final normalized
page coordinates with trim/rotation already applied. Consumers do not rotate
them again. Apply slot RGBA times attachment RGBA; normal/additive only. Weighted
vertices sum transformed influences without normalizing the original weights.
The current NP0035 source has315 bones,152 slots,220 meshes and6036 total
vertices. Limits in the manifest are checked before allocation.

## Binary matrix stream

`clips.bin` starts with eight bytes `BAPLN1\0\0`. Each manifest descriptor binds
an offset, byte length, SHA256, frame count, bone count and base clip ID (or
null). Chunks store a little-endian u32 matrix-stream length, u32 slot-JSON
length, then the matrix stream and UTF-8 slot JSON. File/chunk ranges are exact.

Matrix values use P1's nine-decimal world serialization as signed integers
scaled by1,000,000,000. Flatten frame-major, bone-major, then six components.
Each frame is a temporal difference from its preceding quantized frame (zero
before frame0). A dependent clip first subtracts the matching frame of a shared
idle base, then applies the temporal difference. Decode in reverse order and
divide by1e9; perform skinning in double and convert to Canvas Float32 last.

Unsigned integers are minimal base128 little-endian varints, at most10 bytes.
For a nonzero signed delta v, token=`zigzag(v)+1`, where zigzag maps nonnegative
v to2v and negative v to(-2v-1). Token0 is followed by a positive run length of
zero deltas. Token1, zero-length runs, overlong encodings, integer overflow and
runs past the declared element count are rejected. Runs may span frame boundaries.
Slot JSON is one list per frame, using P1 slot-change records; frame0 carries
the complete slot state. Colors are finite0..1 and attachments must belong to
the matching geometry slot or be null.

## Time and composition policy

The full37 source clips are indexed by their original names and typed as pose,
idle, expression, blink or control. Source duration, frame count, fps, repeat,
one-shot and whether the source is placed over idle are explicit metadata.
The primary idle bank uses30fps and the P1 endpoint convention:201 frames with
200 playable intervals. Consumers keep the body phase when switching dialogue
expressions, rather than restarting idle on every line.

Front/left/right poses are applied before idle. All37 original source banks
retain their authored timelines. Additional22 dialogue expression banks hold
the final authored facial state over the common idle phase. Every complete
combination is evaluated offline with all constraints; local facial keys are
not added to a constrained idle in the application. This avoids the P026-transform
overlap counterexample. All37 source names remain available in the descriptor
index; control/one-shot clips are labeled and are not automatic dialogue choices.

The current production candidate also supplies22 fully baked expression+blink
banks for the22 expression sources. Blink has a fixed shared idle-phase
window and is applied only within that window; after it the expression layer
returns. These optional banks are disabled until CF/user visual approval. They
are derived variants, not extra original source clips (37 source +22 held +22
optional blink descriptors). There is no runtime
matrix overlay or constraint solving. Six `PlanaExpression` mappings are chosen
in the CF confirmation UI; they are not inferred from clip numbers.

Vertex references include all meshes and visibility at declared exact frame
indices. Independent consumer tolerance is1e-4 at baked frames, including final
Float32 vertices. This is serialization/skinning agreement, not game visual
approval or an error bound for every interpolated time. The P1 midpoint/blink
limitations remain subject to the x2y user gate. Reduced motion selects a fixed
pose in the consumer.

## Installed assets and fallback

R-44: this bundle is produced on the user's PC by first-run preparation
(`core/plana_clean`, R-48) and lives in the cache below; it is not shipped.
Expected cache: `<user-root>/assets/plana/np0035/v2/`, with `owner.json`,
`current.json`, `last-attempt.json` and immutable generation directories named
`<source-pin-digest>-<cache-manifest-sha16>[-repair-nonce8]/`. Each generation has
exactly `texture.png`, `atlas.txt`, `manifest.json` and `motion/` (this format's
`manifest.json`, `geometry.json`, `clips.bin`). No raw skeleton or bundle is copied.
Preparation uses only the existing exact keyless NP0035 addresses, verifies all
raw match keys before decoding, and publishes a complete immutable generation.
The protocol reports `ready`, `missing` or `pin_mismatch` and a bounded reason;
missing installation, missing cache or pin mismatch shows the dialogue strip
without a character. A valid old generation is retained rather than overwritten.

The `plana.assets.status` response provides safe source-pin metadata
and verified local file paths for the baked bundle and ready texture. Paths are
for local rendering and must not enter user-facing diagnostic logs. First-run
`assets.prepare` includes a `plana` stage and its prepared/failed file counts.
Detailed status/schema and synthetic production fixtures are in
`plana-assets-v1.md`, `plana-assets-v1.schema.json` and
`fixtures/plana_assets_v1.json`; CF uses Mock until the contract commit and paired gate.

The P3 candidate has37 authored +44 derived descriptors,201 frames each,
15,125,851 bytes across the three files and a5,970,024-byte size-check ZIP.
Source IDs use `src:<original-name>`; dialogue banks use `hold:00..20/99`
and optional `blink:00..20/99`. `duration` is the sampled bank length;
`source_duration` retains the authored timeline and `play_duration` specifies
the playable interval. A source one-shot clamps to its authored play interval;
repeat banks wrap at their declared play duration, not at frame_count/fps.
Consumers retain the common body phase for dialogue bank switches. Optional
blink banks are marked `default_enabled:false` and need user visual approval.

1.0 releases carry no bundle: packaging rule 9 refuses `backend/data/plana/v1/`
even when it is valid. The developer-only `backend/tools/plana_bake/stage.py`
remains for refusal tests. Never copy source assets, vertex references or the
installed cache into the build.

"""Inspect release members under the twelve OW-B2 content checks."""
from __future__ import annotations

import base64
import binascii
import hashlib
import io
import os
import re
import struct
import tarfile
import zipfile
import zlib
from collections import Counter, OrderedDict
from pathlib import Path, PurePosixPath

TOOL_VERSION = "owb2-0.1.1-release.2"
BLOCK, REVIEW = "BLOCK", "REVIEW"
KINDS = OrderedDict([
    (1, "압축 묶음 안 그림"), (2, "전투 자료"), (3, "게임 카탈로그 지도 · 설치 경로"), (4, "그림 확장자 목록 밖"),
    (5, "검사 경로 밖 그림"), (6, "그림이 아닌 형식의 그림"), (7, "UI 그림(파일별 SHA 승인 없음)"), (8, "폰트"),
    (9, "Plana 구운 묶음"), (10, "개인 경로 · 비밀"), (11, "컴파일된 앱 안 내장 그림"), (12, "거부 목록"),
])

# ---------------------------------------------------------------- reference lists (evidence in comments)
# package_release.py:32 IMAGES — the packager's own image suffixes.
PACKAGER_IMAGES = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".dds", ".tga"}
IMAGE_EXT = PACKAGER_IMAGES | {".gif", ".ico", ".cur", ".tif", ".tiff", ".psd", ".svg", ".ktx", ".ktx2", ".astc", ".pvr",
                               ".exr", ".hdr", ".avif", ".heic", ".heif", ".jxl", ".jp2", ".pbm", ".pgm", ".ppm", ".icns"}
FONT_EXT = {".ttf", ".otf", ".ttc", ".otc", ".woff", ".woff2", ".fnt", ".eot", ".pfb"}
ARCHIVE_EXT = {".zip", ".7z", ".rar", ".tar", ".gz", ".tgz", ".xz", ".bz2", ".zst", ".lz4", ".cab", ".jar", ".apk", ".whl"}
# frontend/assets/fonts (HEAD 391689d83) — public fonts. Gyeonggi Medium also = package_release.py:34 GYEONGGI_SHA256.
APPROVED_FONT_SHA = {
    "da6fc2e29f3fdc1f25a1f94e18549040acef06ac8d7d9dc373e0f6eabbcae8da": "GyeonggiTitle-Medium(공개판)",
    "2e91915fab54df71cc9598ebf608b2bdb54c6fe3c066ac61dff0bc44fca71cc7": "Pretendard-Bold",
    "d39e50e4bb52b4993b6a4eeb821a171254745bd824446af01e1f616b89fface0": "Pretendard-Medium",
    "3ffbacde6ab8411f1d2db54bb9b1f0b3ee2a738932033722cf0388c06aed1c93": "Pretendard-Regular",
    "c89bc43027dc7cde5726e96223376f8eec09302b2fc1f8147fd5b57cfc376118": "Pretendard-SemiBold",
}
# Flutter's own icon fonts change bytes with the SDK; they are allowed by exact place only (R3-6 A14).
APPROVED_FONT_PATHS = {"data/flutter_assets/fonts/MaterialIcons-Regular.otf",
                       "data/flutter_assets/packages/cupertino_icons/assets/CupertinoIcons.ttf"}
# backend/assets/recognition/asset_pack/manifest.json fonts — game originals (MainFont / MainFont_Bold).
GAME_FONT_SHA = {
    "11a877937389617c0fa4ba621d0a75da2e36b22556d0faded51401697ff29fb0": "게임 원본 MainFont(GyeonggiTitle-Medium 이름)",
    "f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6": "게임 원본 MainFont_Bold(GyeonggiTitle-Bold 이름)",
}
# Reviewed pictures: the synthetic tutorial text panel (OW-B K2, 4 places, same bytes).
APPROVED_IMAGE_SHA = {"40ed07701aeeedbbe845f37615ff9d3e1fb56f23c35ddc873634f0c8aa449e78": "합성 튜토리얼 글자 판(OW-B K2)"}
# Deny list = package_release.py:36-43 PROHIBITED_* ∪ sync_windows_release.ps1:101-103 ∪ game client names.
DENY_NAMES = {"fmod.dll", "fmodstudio.dll", "fmodl.dll", "gameassembly.dll", "global-metadata.dat", "unityplayer.dll",
              "exceldb.db", "excel.zip", ".npmrc", ".pypirc", "credentials", "credentials.json", ".ba_planner_build.json",
              "ba-data.lock", "config.json", "developer_tools.py", ".env"}
DENY_DIRS = {"test", "tests", "fixtures", "__tests__", ".git", ".svn", ".hg", ".aws", ".ssh", "profiles", "repository",
             "logs", "debug", "scan-results", "screenshots", "recognition-assets", "recognition-synth-cache", "user-data",
             "developer_tools"}
DENY_SUFFIX = (".db", ".sqlite", ".sqlite3", ".db-wal", ".db-shm", ".db-journal", ".pem", ".key", ".pfx", ".p12",
               ".bundle", ".unity3d", ".assets", ".ress", ".resource", ".skel", ".atlas")
KEY_TOOL = re.compile(r"(?:get_(?:jp|steam)_key|read_iori_combat|extract_(?:jp|steam)_keys?)\.(?:py|ps1|cmd|bat|exe)\Z")

# ---------------------------------------------------------------- content patterns
RE_BATTLE_PATH = re.compile(r"(?i)(?:^|/)(?:battle_rules|battle_spec|bosses|animation-spectrum|skill-logic-full|animation-events)(?:/|$)|(?:^|/)battle_execution_dto\.py$")
# Every pattern below runs in linear time: no unbounded run followed by a literal it has to backtrack into.
RE_SCHEMA_VALUE = re.compile(r'"(schema|kind)"\s*:\s*"([^"\\]{0,200})"', re.I)
CODE_EXT = {".py", ".dart", ".js", ".ts", ".ps1", ".cs", ".cpp", ".h", ".c", ".rs", ".go", ".kt", ".java"}
RE_BATTLE_WORD = re.compile(r"battle|animation-spectrum|skill-logic|groggy", re.I)
RE_CATALOG_PATH = re.compile(r"(?i)(?:^|/)(?:asset_map|asset-map)(?:/|\.|$)|ui-template-spec")
RE_CATALOG_TEXT = re.compile(r"Assets/_MX/|(?<=[A-Za-z0-9_\-])\.bundle\"|steamapps[\\/]+common|BlueArchive_Data|GameData[\\/]+(?:Windows|Android)|"
                             r"\bpath_id\b|TableBundles", re.I)
RE_PLANA_PATH = re.compile(r"(?i)(?:^|/)plana(?:_baked)?/|(?:^|/)clips\.bin$|(?:^|/)geometry\.bin$")
RE_PLANA_TEXT = re.compile(r'"(?:skel_sha256|atlas_text_sha256|clips_sha256)"')
RE_USERS = re.compile(r"(?i)(?:\b[a-z]:|(?<![a-z0-9_])/[a-z](?=/))(?:\\\\|\\|/)+users(?:\\\\|\\|/)+([^\\/\s\"'<>|:*?,;)\]}`\x00]+)")
PLACEHOLDER_USERS = {"<user>", "<username>", "user", "username", "public", "default", "default user", "all users", "<you>",
                     "you", "name", "%username%", "$env:username", "runneradmin", "<name>", "me", "...", "…", "*", "<u>", "x",
                     "foo", "example", "<사용자>", "<계정>", "{user}", "{username}", "$user", "$username", "%user%"}
RE_SECRET_STRICT = re.compile(rb"-----BEGIN [A-Z ]*PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{36,}\b|\bgithub_pat_[A-Za-z0-9_]{22,}|"
                              rb"\bAKIA[0-9A-Z]{16}\b|\bxox[baprs]-[A-Za-z0-9-]{10,}")
RE_SECRET_ASSIGN = re.compile(r"(?i)\b(?:api[_-]?key|secret|token|passwd|password|private[_-]?key|access[_-]?key|client[_-]?secret|"
                              r"decrypt(?:ion)?[_-]?key|aes[_-]?key)\b[\"']?\s*[:=]\s*[\"'][A-Za-z0-9+/=_\-]{16,}[\"']")
RE_B64_IMG = re.compile(rb"(?:iVBORw0KGgo|/9j/4|R0lGODlh|R0lGODdh|UklGR[A-Za-z0-9+/]{4}AABXRUJQ)[A-Za-z0-9+/=]{24,}")
RE_B64_LINES = re.compile(rb"[A-Za-z0-9+/=\n]+")
# R-100: the app ZIP also carries ImageFont.py compiled; its reviewed base64 image (sha below) is approved there too.
PILLOW_FONT_PYC = "backend/.venv/Lib/site-packages/PIL/__pycache__/ImageFont.cpython-311.pyc"
PILLOW_FONT_IMAGE = "afdc82adb778486c71c5cc9c6f88623b3c7e5044e80ff7b32d973663eff31ed0"
# R-100 · ㉓ (CM 2026-12-05 00:30 3): three compiled sources keep format-detection constants (b"GIF87a" · b"GIF89a"),
# not pictures. Approved by exact member + whole-file sha only (unchecked-hash .pyc of the same source is byte-stable).
REVIEWED_SIGNATURE_PYC = {
    "backend/.venv/Lib/__pycache__/imghdr.cpython-311.pyc":
        "9e274537cf8a0092ab12a2c185daec01c5c1312fa9e144cf5f190703b856c0c3",
    "backend/.venv/Lib/email/mime/__pycache__/image.cpython-311.pyc":
        "2961efe57cbb4ca8467c2eff58331f042a72b107047d60f65ee0db600d62be47",
    "backend/.venv/Lib/site-packages/PIL/__pycache__/GifImagePlugin.cpython-311.pyc":
        "4a9eda7d26dca6868088dd32f220228cbe11f02cb744480d822e70420f8def6d",
}
RE_NUMBER_RUN = re.compile(r"\[([0-9,\s]{2047,})\]")  # candidate arrays; counted and range-checked in Python
RE_BITS_HEX = re.compile(r'"bits_hex"\s*:')
PNG_SIG = b"\x89PNG\r\n\x1a\n"


# ---------------------------------------------------------------- byte helpers
def sha256(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def magic_of(head: bytes) -> str:
    if head.startswith(PNG_SIG):
        return "PNG"
    if head.startswith(b"\xff\xd8\xff"):
        return "JPEG"
    if head[:6] in (b"GIF87a", b"GIF89a"):
        return "GIF"
    if head.startswith(b"RIFF") and head[8:12] == b"WEBP":
        return "WEBP"
    if head.startswith(b"BM") and len(head) >= 10 and head[6:10] == b"\x00\x00\x00\x00":
        return "BMP"
    if head.startswith(b"\x00\x00\x01\x00") and len(head) >= 6 and head[4] > 0:
        return "ICO"
    if head.startswith(b"II*\x00") or head.startswith(b"MM\x00*"):
        return "TIFF"
    if head.startswith(b"8BPS"):
        return "PSD"
    if head.startswith(b"\xabKTX"):
        return "KTX"
    if head.startswith(b"DDS "):
        return "DDS"
    if head[4:12] in (b"ftypavif", b"ftypheic", b"ftypheix", b"ftypmif1"):
        return "AVIF/HEIC"
    if head.startswith(b"\x76\x2f\x31\x01"):
        return "EXR"
    if head.startswith(b"PK\x03\x04") or head.startswith(b"PK\x05\x06"):
        return "ZIP"
    if head.startswith(b"\x1f\x8b"):
        return "GZIP"
    if head.startswith(b"7z\xbc\xaf\x27\x1c"):
        return "7Z"
    if head.startswith(b"Rar!"):
        return "RAR"
    if head.startswith(b"\x00\x01\x00\x00\x00") or head.startswith(b"true"):
        return "TTF"
    if head.startswith(b"OTTO"):
        return "OTF"
    if head.startswith(b"ttcf"):
        return "TTC"
    if head.startswith(b"wOFF") or head.startswith(b"wOF2"):
        return "WOFF"
    if head.startswith(b"\x93NUMPY"):
        return "NPY"
    if head.startswith(b"MZ"):
        return "PE"
    if head.startswith(b"\x7fELF"):
        return "ELF"
    if head.startswith(b"UnityFS") or head.startswith(b"UnityWeb") or head.startswith(b"UnityRaw"):
        return "UNITY"
    return ""


IMAGE_MAGIC = {"PNG", "JPEG", "GIF", "WEBP", "BMP", "ICO", "TIFF", "PSD", "KTX", "DDS", "AVIF/HEIC", "EXR"}
FONT_MAGIC = {"TTF", "OTF", "TTC", "WOFF"}


def is_text(raw: bytes) -> bool:
    if raw.startswith((b"\xff\xfe", b"\xfe\xff")):
        return True
    return b"\x00" not in raw[:8192]


def decode_text(raw: bytes) -> str:
    if raw.startswith((b"\xff\xfe", b"\xfe\xff")):
        try:
            return raw.decode("utf-16")
        except UnicodeDecodeError:
            return ""
    return raw.decode("utf-8", errors="replace")


def png_info(raw: bytes, start: int = 0):
    """(width, height, end_offset) of a PNG starting at start, or None. Walks chunks up to IEND."""
    if raw[start:start + 8] != PNG_SIG or len(raw) < start + 33 or raw[start + 12:start + 16] != b"IHDR":
        return None
    width, height = struct.unpack(">II", raw[start + 16:start + 24])
    pos = start + 8
    while pos + 12 <= len(raw):
        length = struct.unpack(">I", raw[pos:pos + 4])[0]
        kind = raw[pos + 4:pos + 8]
        pos += 12 + length
        if kind == b"IEND":
            return width, height, pos
        if length > len(raw):
            break
    return width, height, None


def svg_like(text: str) -> bool:
    return "<svg" in text[:4096].lower()


def users_name_ok(name: str, current: str) -> bool:
    low = name.strip().lower()
    if low == current:
        return False
    return low in PLACEHOLDER_USERS or low.startswith(("<", "%", "$", "{"))


# ---------------------------------------------------------------- entries
class Entry:
    def __init__(self, path: str, logical: str, size: int, reader):
        self.path, self.logical, self.size, self._reader = path, logical, size, reader

    def read(self) -> bytes:
        return self._reader()


class Checker:
    def __init__(self, ui_images):
        self.ui_images = frozenset(ui_images)
        self.current_user = Path(os.environ.get("USERPROFILE", "")).name.lower()
        self.hits: list[list] = []
        self.stats = Counter()

    def hit(self, kind, severity, entry_path, where, detail):
        self.hits.append([kind, severity, entry_path, where, detail])

    # ---- per entry
    def check(self, entry: Entry, inside: str = "", depth: int = 0):
        logical = entry.logical
        shown = (inside + "!" + entry.path) if inside else entry.path
        parts = logical.lower().split("/")
        leaf = parts[-1]
        ext = PurePosixPath(leaf).suffix.lower()
        self.stats["files" if not inside else "archive members"] += 1
        # 12 deny list (paths only)
        if leaf in DENY_NAMES or leaf.startswith(".env.") or leaf.endswith(".env") or leaf.endswith(DENY_SUFFIX) or KEY_TOOL.fullmatch(leaf):
            self.hit(12, BLOCK, shown, "", "거부 이름 · 확장자: " + leaf)
        bad_dirs = [d for d in parts[:-1] if d in DENY_DIRS]
        if bad_dirs:
            self.hit(12, BLOCK, shown, "", "거부 폴더: " + "/".join(sorted(set(bad_dirs))))
        # 2 battle, 3 catalog map, 9 plana (paths)
        if RE_BATTLE_PATH.search(logical):
            self.hit(2, BLOCK, shown, "", "전투 자료 경로")
        if RE_CATALOG_PATH.search(logical):
            self.hit(3, BLOCK, shown, "", "게임 카탈로그 지도 경로")
        if RE_PLANA_PATH.search(logical):
            self.hit(9, BLOCK, shown, "", "Plana 구운 묶음 경로")
        raw = entry.read()
        head = raw[:64]
        magic = magic_of(head)
        digest = None
        # images (by magic or by extension)
        is_image = magic in IMAGE_MAGIC or ext in IMAGE_EXT
        if not is_image and ext == "" and svg_like(decode_text(raw[:4096])) and is_text(raw):
            is_image = True
        if ext == ".svg":
            is_image = True
        if is_image:
            self.stats["images"] += 1
            digest = sha256(raw)
            dims = ""
            info = png_info(raw) if magic == "PNG" else None
            if info:
                dims = "%dx%d" % (info[0], info[1])
            approved = bool(not inside and logical in self.ui_images and info
                            and min(info[:2]) > 0 and info[2] == len(raw))
            detail = "%s %s sha256 %s…" % (magic or ext, dims, digest[:12])
            if approved:
                self.stats["images approved"] += 1
            elif inside:
                self.hit(1, BLOCK, shown, "", "압축 묶음 안 그림 " + detail)
            elif magic in IMAGE_MAGIC and ext not in IMAGE_EXT:
                self.hit(6, BLOCK, shown, "", "확장자를 바꾼 그림 " + detail)
            elif ext in IMAGE_EXT and ext not in PACKAGER_IMAGES:
                self.hit(4, BLOCK, shown, "", "포장기 그림 확장자 밖 " + detail)
            elif logical.lower().startswith("data/flutter_assets/assets/"):
                self.hit(7, BLOCK, shown, "", "UI 그림, SHA 승인 없음 " + detail)
            else:
                where = "포장기 검사 경로 밖" if not logical.lower().startswith("backend/") else "백엔드(포장기 규칙도 막는 자리)"
                self.hit(5, BLOCK, shown, "", where + " 그림 " + detail)
            return
        # fonts
        if magic in FONT_MAGIC or ext in FONT_EXT:
            self.stats["fonts"] += 1
            digest = sha256(raw)
            if digest in GAME_FONT_SHA:
                self.hit(8, BLOCK, shown, "", "게임 원본 폰트 SHA: " + GAME_FONT_SHA[digest])
            elif digest in APPROVED_FONT_SHA or (not inside and logical in APPROVED_FONT_PATHS):
                self.stats["fonts approved"] += 1
            else:
                self.hit(8, BLOCK, shown, "", "승인 목록 밖 폰트 sha256 %s…" % digest[:12])
            return
        # archives (1) — .npz goes to 6
        if ext == ".npz" or ext == ".npy" or magic == "NPY":
            self.hit(6, BLOCK, shown, "", "numpy 배열(그림 · 글자 배열일 수 있음)")
            return
        if magic in ("ZIP", "GZIP", "7Z", "RAR") or ext in ARCHIVE_EXT:
            self.stats["archives"] += 1
            self.check_archive(raw, magic, shown, depth)
            return
        # zlib streams (6). Text inside (e.g. Flutter NOTICES.Z) is fine.
        if ext == ".zlib" or (len(raw) > 64 and raw[0] == 0x78 and raw[1] in (0x01, 0x5E, 0x9C, 0xDA) and not is_text(raw)):
            try:
                out = zlib.decompressobj().decompress(raw, 1 << 22)
            except zlib.error:
                out = None
            if out is not None and not (is_text(out) and out[:1] not in (b"\x00",)):
                self.hit(6, BLOCK, shown, "", "zlib 압축 이진 배열(그림일 수 있음), 풀린 앞부분 %s B" % format(len(out), ","))
                return
        if is_text(raw):
            self.stats["text files"] += 1
            self.check_text(decode_text(raw), raw, logical, shown)
        else:
            self.stats["binary files"] += 1
            self.check_binary(raw, logical, shown)

    def check_archive(self, raw: bytes, magic: str, shown: str, depth: int):
        if depth >= 3:
            self.hit(1, BLOCK, shown, "", "압축 묶음이 3단 넘게 겹침")
            return
        if magic == "ZIP":
            try:
                with zipfile.ZipFile(io.BytesIO(raw)) as archive:
                    for info in archive.infolist():
                        if info.is_dir():
                            continue
                        member = Entry(info.filename, info.filename, info.file_size, lambda i=info, a=archive: a.read(i))
                        self.check(member, inside=shown, depth=depth + 1)
            except (zipfile.BadZipFile, OSError, NotImplementedError, RuntimeError) as error:
                self.hit(1, BLOCK, shown, "", "열 수 없는 ZIP(%s)" % type(error).__name__)
            return
        if magic == "GZIP":
            try:
                with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tar:
                    for member in tar.getmembers():
                        if member.isfile():
                            handle = tar.extractfile(member)
                            data = handle.read() if handle else b""
                            self.check(Entry(member.name, member.name, member.size, lambda d=data: d), inside=shown, depth=depth + 1)
                return
            except (tarfile.TarError, OSError):
                try:
                    data = zlib.decompress(raw, 31)
                    self.check(Entry("(gzip 내용)", "(gzip 내용)", len(data), lambda d=data: d), inside=shown, depth=depth + 1)
                    return
                except zlib.error:
                    pass
        self.hit(1, BLOCK, shown, "", "안을 볼 수 없는 압축 형식(%s)" % (magic or "확장자"))

    def check_text(self, text: str, raw: bytes, logical: str, shown: str):
        lower = logical.lower()
        app_code = not lower.startswith("backend/.venv/")
        is_code = PurePosixPath(lower).suffix in CODE_EXT
        battle_keys = {m.group(1).lower() for m in RE_SCHEMA_VALUE.finditer(text[:65536]) if RE_BATTLE_WORD.search(m.group(2))}
        if "schema" in battle_keys:
            self.hit(2, BLOCK, shown, "", "전투 자료 schema 표시(파일이 스스로 전투 자료라고 밝힘)")
        elif "kind" in battle_keys:
            # e.g. the release snapshot lists lock extract kinds by name: a name, not the data itself
            self.hit(2, REVIEW, shown, "", "전투 연구 자료 이름(kind 값)만 나옴 — 내용은 아님")
        if RE_PLANA_TEXT.search(text):
            self.hit(9, BLOCK, shown, "", "Plana 묶음 manifest 표시(skel · atlas SHA)")
        catalog = RE_CATALOG_TEXT.findall(text)
        if catalog:
            n = len(catalog)
            if lower.startswith("backend/assets/recognition/spec/"):
                self.hit(3, REVIEW, shown, "", "게임 Addressable 경로 · 번들 이름 표시 %d곳(N1 판단 필요 묶음)" % n)
            elif is_code and app_code:
                self.hit(3, REVIEW, shown, "", "코드 안 게임 경로 문자열 %d곳(첫 실행 추출 · 런타임 코드일 수 있음)" % n)
            elif app_code:
                self.hit(3, BLOCK, shown, "", "게임 Addressable 경로 · 번들 이름 · 설치 경로 표시 %d곳" % n)
        # 6 hidden pixels in text
        for m in RE_B64_IMG.finditer(raw):
            if (shown == "app/backend/.venv/Lib/site-packages/PIL/ImageFont.py"
                    and logical == "backend/.venv/Lib/site-packages/PIL/ImageFont.py"
                    and m.start() == 45248 and sha256(raw) == "e9601111f8817e8387fd792b3643e709a5a11febea43cb49de1732e776ba5f60"):
                # The reviewed Pillow literal is split across lines.
                image = base64.b64decode(raw[45248:45248 + 1746])
                if sha256(image) == "afdc82adb778486c71c5cc9c6f88623b3c7e5044e80ff7b32d973663eff31ed0":
                    self.stats["embedded approved"] += 1
                    continue
            self.check_embedded_b64(m.group(0), shown, 6, "글자 안 base64 그림")
        for m in RE_NUMBER_RUN.finditer(text):
            values = [v for v in re.split(r"[\s,]+", m.group(1)) if v]
            if len(values) >= 1024 and all(len(v) <= 3 and int(v) <= 255 for v in values):
                self.hit(6, BLOCK, shown, "줄 %d" % (text.count("\n", 0, m.start()) + 1),
                         "0-255 정수 %s개 배열(픽셀일 수 있음)" % format(len(values), ","))
                break
        if not is_code and RE_BITS_HEX.search(text):
            self.hit(6, BLOCK, shown, "", "bits_hex 마스크(자료 파일)")
        # 10 personal paths and secrets (line numbers only, never the value)
        for m in RE_USERS.finditer(text):
            if not users_name_ok(m.group(1), self.current_user):
                self.hit(10, BLOCK, shown, "줄 %d" % (text.count("\n", 0, m.start()) + 1), "Users 아래 사람 이름이 든 절대 경로(값 생략)")
        if app_code:
            for m in RE_SECRET_ASSIGN.finditer(text):
                self.hit(10, REVIEW, shown, "줄 %d" % (text.count("\n", 0, m.start()) + 1), "비밀 값 꼴 대입(값 생략)")
        for m in RE_SECRET_STRICT.finditer(raw):
            self.hit(10, BLOCK, shown, "바이트 %d" % m.start(), "키 · 토큰 꼴(값 생략)")

    def check_embedded_b64(self, chunk: bytes, shown: str, kind: int, label: str):
        data = chunk[: len(chunk) - len(chunk) % 4]
        try:
            raw = base64.b64decode(data, validate=False)
        except (binascii.Error, ValueError):
            return
        digest = sha256(raw)
        info = png_info(raw)
        dims = "%dx%d" % (info[0], info[1]) if info else "?"
        if info and info[2] is not None:
            digest = sha256(raw[:info[2]])
        if digest in APPROVED_IMAGE_SHA:
            self.stats["embedded approved"] += 1
            return
        if info and info[0] * info[1] <= 4:
            self.stats["embedded tiny"] += 1
            return
        self.hit(kind, BLOCK, shown, "", "%s %s sha256 %s…" % (label, dims, digest[:12]))

    def check_binary(self, raw: bytes, logical: str, shown: str):
        cpython_icons = {}
        if (logical == "backend/.venv/Scripts/python.exe" and shown == "app/" + logical
                and sha256(raw) == "01fd1819096d112696bd2152068c1195c9bd4f57b6ab776eddd98d66d44b8259"):
            cpython_icons = {
                11912: "340f2558a86deacf822e4fc71aa76b57eced007eafa8fc0f5f4c36db0fee036b",
                42440: "ca773d78ea0b81263cba18acf2845fdc4b53a689bcf5b78e1eb06942f13220df",
            }
        runner_icons = set()
        if raw.startswith(b"MZ") and logical == "ba_planner_v7.exe" and shown == "app/ba_planner_v7.exe":
            from tools.release_runner_icon import runner_icon_offsets
            runner_icons = runner_icon_offsets(raw)
        elif logical == shown == 'BA Planner v7.exe':
            from tools.release_runner_icon import runner_icon_offsets
            runner_icons = runner_icon_offsets(raw, launcher=True)
        # 11 pictures compiled into binaries (PNG signature / base64 PNG text / JPEG-GIF signatures)
        start = 0
        while True:
            at = raw.find(PNG_SIG, start)
            if at < 0:
                break
            info = png_info(raw, at)
            end = info[2] if info and info[2] else at + 8
            if info:
                piece = raw[at:end] if info[2] else raw[at:at + 33]
                digest = sha256(piece)
                if at in runner_icons or cpython_icons.get(at) == digest or digest in APPROVED_IMAGE_SHA:
                    self.stats["embedded approved"] += 1
                elif info[0] * info[1] <= 4:
                    self.stats["embedded tiny"] += 1
                else:
                    self.hit(11, BLOCK, shown, "바이트 %d" % at, "내장 PNG %dx%d sha256 %s…" % (info[0], info[1], digest[:12]))
            start = max(end, at + 8)
        for m in RE_B64_IMG.finditer(raw):
            if (shown == "app/" + PILLOW_FONT_PYC and logical == PILLOW_FONT_PYC
                    and sha256(base64.b64decode(RE_B64_LINES.match(raw, m.start()).group(0))) == PILLOW_FONT_IMAGE):
                # R-100: the same reviewed Pillow literal as ImageFont.py, compiled; its lines stay joined by \n.
                self.stats["embedded approved"] += 1
                continue
            self.check_embedded_b64(m.group(0), shown, 11, "앱 안 base64 그림")
        reviewed_signatures = (shown == "app/" + logical
                               and REVIEWED_SIGNATURE_PYC.get(logical) == sha256(raw))
        for sig, label in ((b"\xff\xd8\xff\xe0\x00\x10JFIF", "JPEG"), (b"\xff\xd8\xff\xe1", "JPEG(Exif)"), (b"GIF89a", "GIF"), (b"GIF87a", "GIF")):
            count = raw.count(sig)
            if count and reviewed_signatures:
                self.stats["embedded approved"] += 1
            elif count:
                self.hit(11, REVIEW, shown, "", "내장 %s 서명 %d곳(내용 확인 필요)" % (label, count))
        # 10 user paths in binaries (ASCII and UTF-16LE)
        found = 0
        for pattern in (re.compile(rb"(?i)[a-z]:[\\/]+users[\\/]+([^\\/\x00\"'<>|:*?\s]{1,64})"),
                        re.compile(rb"(?i)(?:[a-z]\x00):\x00[\\/]\x00(?:u\x00s\x00e\x00r\x00s\x00)[\\/]\x00((?:[^\\/\x00]\x00){1,64})")):
            for m in pattern.finditer(raw):
                name = m.group(1).replace(b"\x00", b"").decode("utf-8", "replace")
                if not users_name_ok(name, self.current_user):
                    found += 1
        if found:
            self.hit(10, BLOCK, shown, "", "이진 안 Users 아래 사람 이름이 든 경로 %d곳(값 생략, 빌드 경로 · PDB일 수 있음)" % found)
        for m in RE_SECRET_STRICT.finditer(raw):
            self.hit(10, BLOCK, shown, "바이트 %d" % m.start(), "키 · 토큰 꼴(값 생략)")

    # ---- report
    def summary(self):
        by_kind = OrderedDict((k, Counter()) for k in KINDS)
        for kind, severity, *_ in self.hits:
            by_kind[kind][severity] += 1
        return by_kind


def inspect_release_members(stage, members, expected, ui_images):
    """Pin and inspect exactly the members to be written, or actually read from the ZIP."""
    checker = Checker(ui_images=ui_images)
    seen = set()
    for name, read in members:
        if name in seen or name not in expected:
            raise ValueError(f'{stage}: unexpected or duplicate release member')
        seen.add(name)
        raw = read()
        if len(raw) != expected[name]['bytes'] or sha256(raw) != expected[name]['sha256']:
            raise ValueError(f'{stage}: release member bytes differ: {name}')
        checker.check(Entry(name, name.removeprefix('app/'), len(raw), lambda: raw))
    if seen != set(expected):
        raise ValueError(f'{stage}: release member missing')
    for kind, severity, name, where, _ in checker.hits:
        if severity == BLOCK:
            raise ValueError(f'{stage}: release content blocked (rule {kind}, {name}, {where})')
    return {'checker': TOOL_VERSION, 'files': len(seen), 'rules': {str(k): dict(v) for k,v in checker.summary().items()},
            'review': [{'rule': kind, 'member': name, 'where': where} for kind, _, name, where, _ in sorted(checker.hits)]}



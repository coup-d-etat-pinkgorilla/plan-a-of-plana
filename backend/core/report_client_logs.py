"""R-103 (CM 2026-12-04 14:00): the app's engine log files ride along in a scan report ZIP.

The app writes the masked tail of the engine's stderr and its connection record to
``<user folder>/logs/backend-stderr.log`` and keeps the previous run's file as
``backend-stderr.previous.log`` (frontend ``backend_stderr_log.dart``). A report export
carries each of the two files that exists under ``client/``: at most 64 KiB, newest lines
kept, after this module masks folders and Windows account/computer names once more.

Only the real engine passes the folder (``backend_process``); tests and tutorial practice
pass none, so they never read a log. No other file is read, a link is never followed, and a
missing or unreadable file is left out without failing the report.
"""
from __future__ import annotations

import os
import re
import stat
from pathlib import Path

LOG_NAMES = ('backend-stderr.log', 'backend-stderr.previous.log')
MEMBER_DIR = 'client/'
MEMBER = re.compile(r'client/backend-stderr(?:\.previous)?\.log\Z')
MAX_LOG_BYTES = 64 * 1024
READ_LIMIT = 4 * MAX_LOG_BYTES
TRUNCATED = '[earlier lines omitted]'

_CONTROL = re.compile(r'[\x00-\x08\x0b-\x1f\x7f]')
_TOKEN = re.compile(r'\x00(\d+)\x00')
# Path characters exclude the token NUL so a masked root never joins a later match.
_USER_FOLDER = re.compile(r'(?<![A-Za-z0-9])[A-Za-z]:[\\/]+Users[\\/]+[^\\/:*?"<>|\r\n\x00]+', re.IGNORECASE)
_DRIVE_DIRS = re.compile(r'(?<![A-Za-z0-9])([A-Za-z]):[\\/]+((?:[^\\/:*?"<>|\r\n\x00]+[\\/]+)*)')
# A whole network path (host, share and folders can all name a person); `\\?\` and `\\.\` are local.
_UNC = re.compile(r'(?:^|(?<=[\s\'"(=,:\[]))\\\\(?![?.]\\)[^\s\'"<>|\x00]+', re.MULTILINE)
_SECRET_FIELD = re.compile(r'(token|password|secret|authorization)\s*[:=]\s*\S+', re.IGNORECASE)
_SECRET_OPTION = re.compile(r'(--?(?:token|password|secret|authorization))(?:\s+|=)\S+', re.IGNORECASE)
_BEARER = re.compile(r'bearer\s+\S+', re.IGNORECASE)
_ENV_FOLDERS = ('LOCALAPPDATA', 'APPDATA', 'TEMP', 'TMP', 'USERPROFILE')
_ENV_NAMES = (('USERNAME', '<user-name>'), ('COMPUTERNAME', '<computer-name>'), ('USERDOMAIN', '<user-domain>'))


class _Masker:
    """Folders become placeholders, other absolute folders ``<path>``, names ``<...-name>``.

    Placeholders are held as NUL tokens until the end, so a short account name never
    matches inside a placeholder (the text has no NUL of its own: controls are replaced).
    """

    def __init__(self, user_folder: Path, environ=None):
        environ = os.environ if environ is None else environ
        from core.runtime_paths import BACKEND_DIR
        self._placeholders: list[str] = []
        roots = [(user_folder, '<user-folder>'), (BACKEND_DIR.parent, '<app>')]
        roots += [(Path(environ[key]), '%' + key + '%') for key in _ENV_FOLDERS if environ.get(key)]
        profile = environ.get('USERPROFILE') or ''
        forms: dict[str, tuple[str, str]] = {}
        for root, placeholder in roots:
            text = str(root)
            if len(text) <= 3 or not root.is_absolute():
                continue
            variants = [text]
            if len(profile) > 3 and placeholder != '%USERPROFILE%' and text.casefold().startswith(profile.casefold()):
                variants.append('%USERPROFILE%' + text[len(profile):])  # the app already masked the profile
            for variant in variants:
                for form in (variant, variant.replace('\\', '/')):
                    forms.setdefault(form.casefold(), (form, placeholder))
        self._roots = [(re.compile(re.escape(form), re.IGNORECASE), placeholder)
                       for form, placeholder in sorted(forms.values(), key=lambda row: -len(row[0]))]
        self._names = []
        for key, placeholder in _ENV_NAMES:
            value = (environ.get(key) or '').strip()
            if len(value) >= 3:
                self._names.append((re.compile(r'(?<!\w)' + re.escape(value) + r'(?!\w)', re.IGNORECASE), placeholder))

    def _token(self, placeholder: str) -> str:
        if placeholder not in self._placeholders:
            self._placeholders.append(placeholder)
        return '\x00%d\x00' % self._placeholders.index(placeholder)

    def _drive(self, match) -> str:
        return match[1] + ':\\' + (self._token('<path>') + '\\' if match[2] else '')

    def __call__(self, text: str) -> str:
        for pattern, placeholder in self._roots:
            text = pattern.sub(lambda _match, token=self._token(placeholder): token, text)
        text = _USER_FOLDER.sub(lambda _match: self._token('%USERPROFILE%'), text)
        text = _DRIVE_DIRS.sub(self._drive, text)
        text = _UNC.sub(lambda _match: self._token('<unc-path>'), text)
        for pattern, placeholder in self._names:
            text = pattern.sub(lambda _match, token=self._token(placeholder): token, text)
        # Bearer first: `Authorization: Bearer x` would otherwise lose only the word "Bearer".
        text = _BEARER.sub('Bearer <redacted>', text)
        text = _SECRET_FIELD.sub(lambda match: match[1] + '=<redacted>', text)
        text = _SECRET_OPTION.sub(lambda match: match[1] + '=<redacted>', text)
        return _TOKEN.sub(lambda match: self._placeholders[int(match[1])], text)


def _tail(path: Path):
    """Newest bytes of one regular file (never a link), or None."""
    try:
        if not stat.S_ISREG(os.lstat(path).st_mode):
            return None
        with open(path, 'rb') as handle:
            size = os.fstat(handle.fileno()).st_size
            start = max(0, size - READ_LIMIT)
            handle.seek(start)
            return handle.read(READ_LIMIT), start > 0
    except OSError:
        return None


def _bounded(text: str, cut: bool) -> bytes:
    raw = text.encode('utf-8')
    if not cut and len(raw) <= MAX_LOG_BYTES:
        return raw
    marker = (TRUNCATED + '\n').encode('ascii')
    room = MAX_LOG_BYTES - len(marker)
    if len(raw) > room:
        raw = raw[len(raw) - room:]
        newline = raw.find(b'\n')
        raw = raw[newline + 1:] if newline >= 0 else b''
    return marker + raw


def client_log_files(log_dir, environ=None) -> dict[str, bytes]:
    """ZIP members for the engine log files present in ``log_dir`` (none when it is None)."""
    if log_dir is None:
        return {}
    log_dir = Path(log_dir)
    files: dict[str, bytes] = {}
    masker = None
    for name in LOG_NAMES:
        found = _tail(log_dir / name)
        if found is None:
            continue
        raw, cut = found
        text = raw.decode('utf-8', errors='replace').replace('\r\n', '\n').replace('\r', '\n')
        if cut:
            text = text.partition('\n')[2]  # the first line was read from its middle
        if masker is None:
            masker = _Masker(log_dir.parent, environ)
        files[MEMBER_DIR + name] = _bounded(masker(_CONTROL.sub('?', text)), cut)
    return files

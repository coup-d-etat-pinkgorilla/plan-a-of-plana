"""Public export identity check (AW-54). Standard library only.

Run it on the prepared public export folder after ``git init`` and after the
public identity has been set in that folder's own config -- that is, BEFORE the
first commit -- and again before every push:

    py -3.11 -I backend/tools/check_public_export_identity.py --export-dir <folder>

Exit code 1 (FAIL) when any of these holds:

* the folder is not the top of its own git repository;
* the folder's own config (``git config --local``) lacks user.name or a GitHub
  noreply user.email, or the identity git would write into the next commit
  (``git var GIT_AUTHOR_IDENT`` / ``GIT_COMMITTER_IDENT``, which includes any
  environment override) is not a noreply address or carries a private name;
* an existing commit or annotated tag (all refs) has a non-noreply author,
  committer or tagger email, or a private name;
* a file in the tree (``.git`` excluded), or a path name, contains a private
  value.

Private values are collected on this PC at run time and are never printed or
written anywhere: this PC's git global/system user.name and user.email, the
EMAIL/GIT_AUTHOR_*/GIT_COMMITTER_* environment values, the Windows account name
(``USERNAME`` and the home folder name, which is what appears in
``C:\\Users\\<account>`` paths) and, optionally, one value per line from
``--private-values FILE`` (keep that file outside the export). A value equal to
the public name, the public email or the GitHub login inside the public noreply
address is not private. Files are searched as UTF-8, UTF-16LE and CP949, with
both composed and decomposed Hangul forms. Findings name the file, the line and
the kind of value, never the value itself. Exit code 2 is a usage error.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys
import unicodedata

NOREPLY = re.compile(r'(?:(?P<id>[0-9]+)\+)?(?P<login>[A-Za-z0-9](?:[A-Za-z0-9-]{0,38}))@users\.noreply\.github\.com\Z',
                     re.IGNORECASE)
IDENT = re.compile(r'(?P<name>.*) <(?P<email>[^<>]*)> [0-9]+ [+-][0-9]{4}\Z')
ASCII_WORD = r'(?<![0-9A-Za-z_]){}(?![0-9A-Za-z_])'
MIN_VALUE_LENGTH = 3
ENVIRONMENT_VALUES = ('EMAIL', 'GIT_AUTHOR_NAME', 'GIT_AUTHOR_EMAIL', 'GIT_COMMITTER_NAME', 'GIT_COMMITTER_EMAIL')


def git(export, *args):
    """stdout of one git command in the export folder, or None when git fails."""
    result = subprocess.run(['git', '-C', str(export), *args], capture_output=True, text=True,
                            encoding='utf-8', errors='replace', stdin=subprocess.DEVNULL)
    return result.stdout.rstrip('\n') if result.returncode == 0 else None


def is_noreply(email):
    return bool(email) and NOREPLY.fullmatch(email.strip()) is not None


def collect_private_values(export, public_name, public_email, private_values_file=None, environ=None):
    """Return [(label, value)] of values that must not appear in the public export."""
    environ = os.environ if environ is None else environ
    found = []
    for scope in ('--global', '--system'):
        for key in ('user.name', 'user.email'):
            value = git(export, 'config', scope, '--get', key)
            if value:
                found.append((f'git {scope[2:]} {key}', value))
    for key in ENVIRONMENT_VALUES:
        if environ.get(key):
            found.append((f'environment {key}', environ[key]))
    account = environ.get('USERNAME')
    if account:
        found.append(('Windows account name', account))
    home = environ.get('USERPROFILE') or environ.get('HOME')
    if home:
        found.append(('home folder name', Path(home).name))
    if private_values_file is not None:
        lines = Path(private_values_file).read_text(encoding='utf-8-sig').splitlines()
        for number, line in enumerate(lines, 1):
            if line.strip() and not line.lstrip().startswith('#'):
                found.append((f'--private-values line {number}', line.strip()))
    public = {v.casefold() for v in (public_name, public_email) if v}
    match = NOREPLY.fullmatch(public_email or '')
    if match:
        public.add(match.group('login').casefold())
    values, seen = [], set()
    for label, value in found:
        value = value.strip()
        key = unicodedata.normalize('NFC', value).casefold()
        if len(value) < MIN_VALUE_LENGTH or key in public or key in seen or is_noreply(value):
            continue
        seen.add(key)
        values.append((label, value))
    return values


def value_patterns(values):
    """One compiled pattern per private value (NFC and NFD forms, case-insensitive)."""
    patterns = []
    for label, value in values:
        forms = {unicodedata.normalize('NFC', value), unicodedata.normalize('NFD', value)}
        parts = []
        for form in sorted(forms):
            escaped = re.escape(form)
            # A short ASCII name must stand alone ("ann" is not inside "annual");
            # an email or a non-ASCII value is matched as it is.
            parts.append(ASCII_WORD.format(escaped) if form.isascii() and '@' not in form else escaped)
        patterns.append((label, re.compile('|'.join(parts), re.IGNORECASE)))
    return patterns


def decodings(raw):
    yield 'utf-8', raw.decode('utf-8', 'replace')
    # UTF-16LE text in a file or in a binary resource, at either byte alignment.
    yield 'utf-16le', raw.decode('utf-16-le', 'replace')
    yield 'utf-16le', raw[1:].decode('utf-16-le', 'replace')
    yield 'cp949', raw.decode('cp949', 'replace')


def masked(text, patterns):
    """The text with every private value replaced, safe to print."""
    text = unicodedata.normalize('NFC', text)
    for _label, pattern in patterns:
        text = pattern.sub('<private>', text)
    return text


def scan_tree(export, patterns):
    findings, files = [], 0
    for directory, dirs, names in os.walk(export):
        dirs[:] = sorted(d for d in dirs if d != '.git')
        for name in sorted(names):
            path = Path(directory) / name
            relative = masked(path.relative_to(export).as_posix(), patterns)
            files += 1
            for label, pattern in patterns:
                original = path.relative_to(export).as_posix()
                if pattern.search(unicodedata.normalize('NFC', original)) or pattern.search(original):
                    findings.append(f'path {relative}: contains {label}')
            if path.is_symlink() or not path.is_file():
                continue
            raw = path.read_bytes()
            for label, pattern in patterns:
                lines = {}
                for encoding, text in decodings(raw):
                    for match in pattern.finditer(text):
                        lines.setdefault(text.count('\n', 0, match.start()) + 1, encoding)
                for line, encoding in sorted(lines.items()):
                    findings.append(f'file {relative} line {line} ({encoding}): contains {label}')
    return findings, files


def ident_findings(where, name, email, patterns):
    findings = []
    if not is_noreply(email):
        findings.append(f'{where}: email is not a GitHub noreply address')
    for label, pattern in patterns:
        if name and pattern.search(name):
            findings.append(f'{where}: name contains {label}')
    return findings


def check(export, private_values_file=None, environ=None):
    """Return (findings, facts). findings == [] means PASS."""
    export = Path(export).resolve()
    if not export.is_dir():
        raise ValueError('export folder does not exist')
    top = git(export, 'rev-parse', '--show-toplevel')
    if top is None or Path(top).resolve() != export:
        return ['git: the export folder is not the top of its own repository (run git init there first)'], {}
    public_name = git(export, 'config', '--local', '--get', 'user.name')
    public_email = git(export, 'config', '--local', '--get', 'user.email')
    findings = []
    if not public_name:
        findings.append('git: the export repository has no user.name of its own (git config --local user.name)')
    if not is_noreply(public_email):
        findings.append('git: the export repository has no GitHub noreply user.email of its own '
                        '(git config --local user.email)')
    values = collect_private_values(export, public_name, public_email, private_values_file, environ)
    patterns = value_patterns(values)
    for variable in ('GIT_AUTHOR_IDENT', 'GIT_COMMITTER_IDENT'):
        ident = git(export, 'var', variable)
        match = IDENT.fullmatch(ident or '')
        if match is None:
            findings.append(f'git: next commit {variable} cannot be computed')
        else:
            findings += ident_findings(f'git: next commit {variable}', match.group('name'), match.group('email'), patterns)
    commits = 0
    log = git(export, 'log', '--all', '--format=%H%x00%an%x00%ae%x00%cn%x00%ce')
    for row in (log or '').splitlines():
        commit, author, author_email, committer, committer_email = row.split('\x00')
        commits += 1
        findings += ident_findings(f'commit {commit[:12]} author', author, author_email, patterns)
        findings += ident_findings(f'commit {commit[:12]} committer', committer, committer_email, patterns)
    tags = git(export, 'for-each-ref', '--format=%(objecttype)%00%(refname)%00%(taggername)%00%(taggeremail)',
               'refs/tags')
    for row in (tags or '').splitlines():
        kind, ref, tagger, tagger_email = row.split('\x00')
        if kind == 'tag':
            findings += ident_findings(f'tag {masked(ref, patterns)}', tagger, tagger_email.strip('<>'), patterns)
    tree_findings, files = scan_tree(export, patterns)
    findings += tree_findings
    return findings, {'files': files, 'commits': commits, 'privateValues': len(values)}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--export-dir', type=Path, required=True)
    parser.add_argument('--private-values', type=Path,
                        help='UTF-8 file, one extra private value per line (keep it outside the export)')
    args = parser.parse_args(argv)
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    try:
        findings, facts = check(args.export_dir, args.private_values)
    except (ValueError, OSError) as error:
        print('public export identity check: ERROR ' + type(error).__name__ + ': ' + str(error))
        return 2
    for finding in findings:
        print('  ' + finding)
    print('public export identity check: %s (files %d, commits %d, private values %d, findings %d)' % (
        'FAIL' if findings else 'PASS', facts.get('files', 0), facts.get('commits', 0),
        facts.get('privateValues', 0), len(findings)))
    return 1 if findings else 0


if __name__ == '__main__':
    raise SystemExit(main())

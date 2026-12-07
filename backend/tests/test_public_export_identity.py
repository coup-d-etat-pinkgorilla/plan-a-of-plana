"""AW-54: the public export identity check, run as the real CLI on synthetic git repositories.

Every identity here is synthetic. The child processes get their own global git config, no system
config and synthetic account/home names, so this PC's real identity is never read or printed.
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unicodedata
import unittest

TOOL = Path(__file__).resolve().parents[1] / 'tools' / 'check_public_export_identity.py'
PRIVATE_NAME = 'Synthetic Private Person'
PRIVATE_EMAIL = 'synthetic.private.person@example.invalid'
ACCOUNT = 'synthacct'
PUBLIC_NAME = 'Public Maintainer'
PUBLIC_EMAIL = '1234567+public-login@users.noreply.github.com'
KOREAN = unicodedata.normalize('NFC', '가나다라')


class PublicExportIdentityTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix='ba-aw54-')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        home = self.root / 'home' / ACCOUNT
        home.mkdir(parents=True)
        self.global_config = self.root / 'global.gitconfig'
        self.global_config.write_text(f'[user]\n\tname = {PRIVATE_NAME}\n\temail = {PRIVATE_EMAIL}\n'
                                      '[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n', encoding='utf-8')
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith('GIT_') and key not in {'EMAIL', 'USERNAME', 'USERPROFILE', 'HOME'}}
        self.env.update({'GIT_CONFIG_GLOBAL': str(self.global_config), 'GIT_CONFIG_NOSYSTEM': '1',
                         'USERNAME': ACCOUNT, 'USERPROFILE': str(home), 'HOME': str(home)})
        self.export = self.root / 'export'
        self.export.mkdir()
        (self.export / 'README.md').write_text('# Public project\n\nMIT covers only our code.\n', encoding='utf-8')

    def git(self, *args, env=None):
        subprocess.run(['git', '-C', str(self.export), *args], check=True, capture_output=True,
                       env=env or self.env, stdin=subprocess.DEVNULL)

    def prepare(self, public=True):
        self.git('init', '-q')
        if public:
            self.git('config', '--local', 'user.name', PUBLIC_NAME)
            self.git('config', '--local', 'user.email', PUBLIC_EMAIL)

    def run_tool(self, *extra):
        result = subprocess.run([sys.executable, '-I', str(TOOL), '--export-dir', str(self.export), *extra],
                                capture_output=True, env=self.env, stdin=subprocess.DEVNULL)
        output = result.stdout.decode('utf-8') + result.stderr.decode('utf-8', 'replace')
        for secret in (PRIVATE_NAME, PRIVATE_EMAIL, ACCOUNT, KOREAN):
            self.assertNotIn(secret.casefold(), output.casefold(), 'a private value was printed')
        return result.returncode, output

    def test_prepared_export_with_public_identity_passes_before_and_after_first_commit(self):
        self.prepare()
        code, output = self.run_tool()
        self.assertEqual(0, code, output)
        self.assertIn('identity check: PASS', output)
        self.assertIn('private values 3', output)  # global name, global email, account (home name is the same)
        self.git('add', '-A')
        self.git('commit', '-q', '-m', 'Initial public commit')
        code, output = self.run_tool()
        self.assertEqual(0, code, output)
        self.assertIn('commits 1', output)

    def test_missing_repository_or_local_identity_fails(self):
        code, output = self.run_tool()
        self.assertEqual(1, code)
        self.assertIn('not the top of its own repository', output)
        nested = self.export / 'nested'
        nested.mkdir()
        self.prepare()
        self.export, outer = nested, self.export
        code, output = self.run_tool()
        self.assertEqual(1, code)
        self.assertIn('not the top of its own repository', output)
        self.export = outer
        self.git('config', '--local', '--unset', 'user.email')
        self.git('config', '--local', '--unset', 'user.name')
        code, output = self.run_tool()
        self.assertEqual(1, code)
        # Without its own identity git falls back to this PC's global identity.
        self.assertIn('no GitHub noreply user.email of its own', output)
        self.assertIn('next commit GIT_AUTHOR_IDENT: email is not a GitHub noreply address', output)
        self.assertIn('next commit GIT_COMMITTER_IDENT: name contains git global user.name', output)

    def test_environment_override_of_the_next_commit_fails(self):
        self.prepare()
        self.env['GIT_COMMITTER_EMAIL'] = 'someone.else@example.invalid'
        code, output = self.run_tool()
        self.assertEqual(1, code)
        self.assertIn('next commit GIT_COMMITTER_IDENT: email is not a GitHub noreply address', output)
        self.assertNotIn('someone.else', output)

    def test_commit_made_before_the_public_identity_fails_even_after_config_change(self):
        self.git('init', '-q')
        self.git('add', '-A')
        self.git('commit', '-q', '-m', 'made with the PC identity')
        self.git('config', '--local', 'user.name', PUBLIC_NAME)
        self.git('config', '--local', 'user.email', PUBLIC_EMAIL)
        code, output = self.run_tool()
        self.assertEqual(1, code)
        self.assertIn('author: email is not a GitHub noreply address', output)
        self.assertIn('committer: name contains git global user.name', output)
        self.assertNotIn('next commit', output)  # the next commit itself would be fine

    def test_private_values_in_files_and_paths_are_located_without_printing_them(self):
        self.prepare()
        (self.export / 'docs').mkdir()
        (self.export / 'docs' / 'notes.md').write_text(f'line one\nreach me at {PRIVATE_EMAIL.upper()}\n',
                                                     encoding='utf-8')
        (self.export / 'docs' / 'windows.txt').write_bytes(f'a\r\nb\r\nC:\\Users\\{ACCOUNT}\\AppData\r\n'
                                                           .encode('utf-16-le'))
        (self.export / 'docs' / 'other-words.txt').write_text(f'{ACCOUNT}ed and pre{ACCOUNT} are other words\n',
                                                         encoding='utf-8')
        (self.export / f'{ACCOUNT}-notes.txt').write_text('x\n', encoding='utf-8')
        private = self.root / 'private-values.txt'  # outside the export
        private.write_text(f'# extra values\n{KOREAN}\n', encoding='utf-8')
        (self.export / 'docs' / 'cp949.txt').write_bytes(f'첫 줄\n작성: {KOREAN}\n'.encode('cp949'))
        (self.export / 'docs' / 'nfd.txt').write_text(unicodedata.normalize('NFD', f'{KOREAN} 씀\n'), encoding='utf-8')
        code, output = self.run_tool('--private-values', str(private))
        self.assertEqual(1, code, output)
        self.assertIn('file docs/notes.md line 2 (utf-8): contains git global user.email', output)
        self.assertIn('file docs/windows.txt line 3 (utf-16le): contains Windows account name', output)
        self.assertIn('path <private>-notes.txt: contains Windows account name', output)
        self.assertIn('file docs/cp949.txt line 2 (cp949): contains --private-values line 2', output)
        self.assertIn('file docs/nfd.txt line 1 (utf-8): contains --private-values line 2', output)
        self.assertNotIn('other-words.txt', output)
        self.assertIn('private values 4', output)

    def test_public_login_inside_the_noreply_address_is_not_private(self):
        self.global_config.write_text('[user]\n\tname = public-login\n\temail = ' + PUBLIC_EMAIL
                                      + '\n[init]\n\tdefaultBranch = main\n', encoding='utf-8')
        self.prepare()
        (self.export / 'LINKS.md').write_text('https://github.com/public-login/project\n', encoding='utf-8')
        code, output = self.run_tool()
        self.assertEqual(0, code, output)


if __name__ == '__main__':
    unittest.main()

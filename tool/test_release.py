"""Tests of tool/release.py: python tool/test_release.py

All keys are made for this run and deleted with it. The packages hold only a
manifest, which is all that the checks of a package look at.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'tool'))
sys.dont_write_bytecode = True
import release  # noqa: E402

REPOSITORY = 'http://127.0.0.1:8099/Dayora'
PRODUCTION, DEVELOPMENT = (f'https://{c * 20}.supabase.co' for c in 'pd')


def keystore(folder, name):
    """A disposable signing key with its password in the environment only."""
    path = folder / f'{name}.keystore'
    java = Path(os.environ.get('JAVA_HOME', 'C:/AndroidStudio/jbr'), 'bin/keytool')
    release.run(java, '-genkeypair', '-keystore', path, '-storetype', 'PKCS12', '-alias', 'disposable',
                '-keyalg', 'EC', '-groupname', 'secp256r1', '-validity', '30',
                '-dname', f'CN=Disposable test key {name}', '-storepass:env', 'DAYORA_KEYSTORE_PASSWORD')
    return path


def update_key(folder, name):
    path = folder / f'{name}.pem'
    release.run(release.openssl(), 'genpkey', '-algorithm', 'EC', '-pkeyopt', 'ec_paramgen_curve:P-256', '-out', path)
    return path


def package(folder, code=2, name='1.0.1', app=release.APP, extra='', minimum=26):
    manifest, out = folder / 'AndroidManifest.xml', folder / f'{app}-{code}-{minimum}{bool(extra)}.apk'
    manifest.write_text(f'<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{app}">'
                        f'<application android:hasCode="false" {extra}/></manifest>')
    sdk = release.sdk_tool('aapt2').parents[2]
    release.run(release.sdk_tool('aapt2'), 'link', '-o', out, '--manifest', manifest,
                '-I', sdk / 'platforms/android-36/android.jar', '--min-sdk-version', minimum,
                '--target-sdk-version', '36', '--version-code', code, '--version-name', name)
    return out


class ReleaseScript(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory()
        cls.folder = Path(cls.temporary.name)
        os.environ.update(DAYORA_KEYSTORE_PASSWORD=base64.b64encode(os.urandom(18)).decode(),
                          DAYORA_KEY_ALIAS='disposable')
        cls.own, cls.other = (keystore(cls.folder, n) for n in ('own', 'other'))
        cls.key, cls.foreign = (update_key(cls.folder, n) for n in ('update', 'foreign'))
        os.environ.update(DAYORA_KEYSTORE=str(cls.own), DAYORA_UPDATE_KEY=str(cls.key))
        cls.apk = package(cls.folder)
        cert = release.package(release.sign_apk(cls.apk, cls.folder))['certificates'][0]
        cls.config = cls.folder / 'release.json'
        cls.config.write_text(json.dumps({'repository': REPOSITORY, 'signingCertificateSha256': cert,
                                          'updatePublicKey': release.public_key(cls.key)}))
        cls.notes = cls.folder / 'notes.md'
        cls.notes.write_text('# 1.0.1\n\n- Notes open faster.\n- Größere Schrift passt.\n', encoding='utf-8')
        cls.finished = cls.call(cls, 'prepare', '--first', '--notes', cls.notes, '--apk', cls.apk, out='good')

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def call(self, command, *more, out='out', env=None, config=None, test=True):
        options = ['--config', str(config or self.config)] + (['--test'] if test else [])
        if command == 'prepare':
            options += ['--out', str(self.folder / out)]
        done = subprocess.run([sys.executable, '-X', 'utf8', str(ROOT / 'tool/release.py'), command, *options,
                               *map(str, more)], capture_output=True, text=True, encoding='utf-8',
                              env={**os.environ, **(env or {})})
        return done.returncode, done.stdout + done.stderr

    def refused(self, expected, *more, **options):
        code, text = self.call('prepare', *more, **options)
        self.assertEqual(code, 1, text)
        self.assertIn(expected, text)

    @property
    def result(self):
        return self.folder / 'good/TEST-ONLY-v1.0.1'

    def test_a_release_is_complete_signed_and_valid(self):
        self.assertEqual(self.finished[0], 0, self.finished[1])
        self.assertEqual(sorted(p.name for p in self.result.iterdir()),
                         ['Dayora.apk', 'RELEASE_NOTES.md', 'dayora-update.json'])
        code, text = self.call('verify', self.result)
        self.assertEqual(code, 0, text)
        row, _ = release.read(self.result / release.MANIFEST, release.public_key(self.key))
        self.assertEqual((row['versionCode'], row['versionName'], row['channel']), (2, '1.0.1', 'stable'))
        self.assertEqual(row['apk']['url'], f'{REPOSITORY}/releases/download/v1.0.1/Dayora.apk')
        self.assertEqual(row['notes'][1], 'Größere Schrift passt.')
        self.assertNotIn(os.environ['DAYORA_KEYSTORE_PASSWORD'], self.finished[1])
        self.refused('never overwritten', '--first', '--notes', self.notes, '--apk', self.apk, out='good')

    def test_a_changed_file_is_found(self):
        for name, change in (('Dayora.apk', lambda b: b[:-1] + bytes([b[-1] ^ 1])),
                             (release.MANIFEST, lambda b: b.replace(b'"manifest": "ew', b'"manifest": "eW'))):
            with self.subTest(name):
                copy = Path(tempfile.mkdtemp(dir=self.folder))
                for file in self.result.iterdir():
                    data = file.read_bytes()
                    (copy / file.name).write_bytes(change(data) if file.name == name else data)
                self.assertEqual(self.call('verify', copy)[0], 1)

    def test_the_version_has_to_grow(self):
        last = self.result / release.MANIFEST
        rest = ('--previous', last, '--notes', self.notes)
        self.refused('Version code 2 is not higher', *rest, '--apk', self.apk)
        self.refused('Version 1.0.1 is not higher', *rest, '--apk', package(self.folder, 3))
        code, text = self.call('prepare', *rest, '--apk', package(self.folder, 4, '1.0.10'), out='next')
        self.assertEqual(code, 0, text)

    def test_a_foreign_package_or_key_is_refused(self):
        rest = ('--first', '--notes', self.notes)
        self.refused('not com.dayora.app', *rest, '--apk', package(self.folder, app='com.example.other'))
        self.refused('not signed with the certificate', *rest, '--apk', self.apk,
                     env={'DAYORA_KEYSTORE': str(self.other)})
        self.refused('does not belong to updatePublicKey', *rest, '--apk', self.apk,
                     env={'DAYORA_UPDATE_KEY': str(self.foreign)})
        self.refused('DAYORA_UPDATE_KEY is not set', *rest, '--apk', self.apk, env={'DAYORA_UPDATE_KEY': ''})
        self.refused('Keep it outside', *rest, '--apk', self.apk,
                     env={'DAYORA_UPDATE_KEY': str(ROOT / 'pubspec.yaml')})

    def test_a_required_update_needs_a_reason(self):
        rest = ('--first', '--notes', self.notes, '--apk', self.apk)
        self.refused('needs --reason', *rest, '--priority', 'required')
        self.refused('--minimum is higher', *rest, '--minimum', '3')

    def test_a_real_release_needs_real_values(self):
        code, text = self.call('check', '--first', test=False)
        self.assertEqual(code, 1)
        self.assertIn('repository is not filled in', text)
        code, text = self.call('check', '--first', test=False, config=ROOT / 'config/release.example.json')
        self.assertEqual(code, 1)
        self.assertIn('is not filled in', text)
        real = self.folder / 'real.json'
        real.write_text(json.dumps({**json.loads(self.config.read_text()), 'server': PRODUCTION,
                                    'repository': 'https://github.com/someone/something'}))
        code, text = self.call('check', '--first', test=False, config=real)
        self.assertEqual(code, 1)
        self.assertIn('lib/core/links.dart', text)
        debuggable = package(self.folder, extra='android:debuggable="true"')
        info = release.package(release.sign_apk(debuggable, self.folder))
        with self.assertRaisesRegex(release.Problem, 'debug or test build'):
            release.checked(info, json.loads(self.config.read_text()), test=False)

    def test_production_shares_nothing_with_development(self):
        def saved(name, **values):
            path = self.folder / name
            path.write_text(json.dumps(values))
            return path
        dev = saved('dev.json', SUPABASE_URL=DEVELOPMENT, SUPABASE_PUBLISHABLE_KEY='k1', GOOGLE_WEB_CLIENT_ID='')
        good = {'SUPABASE_URL': PRODUCTION, 'SUPABASE_PUBLISHABLE_KEY': 'k2', 'GOOGLE_WEB_CLIENT_ID': ''}
        release.separate({'server': PRODUCTION}, saved('prod.json', **good), dev)
        for expected, server, change in (
                ('server is not filled in', '', {}),
                ('server is the development project', DEVELOPMENT, {}),
                ('is for another server', PRODUCTION, {'SUPABASE_URL': DEVELOPMENT}),
                ('SUPABASE_PUBLISHABLE_KEY is the one', PRODUCTION, {'SUPABASE_PUBLISHABLE_KEY': 'k1'})):
            with self.subTest(expected), self.assertRaisesRegex(release.Problem, expected):
                release.separate({'server': server}, saved('prod.json', **{**good, **change}), dev)

    def test_the_apk_is_built_for_production_only(self):
        def built(*servers):
            path = self.folder / 'built.apk'
            with zipfile.ZipFile(path, 'w') as apk:
                for name in ('arm64-v8a', 'x86_64') if servers else ():
                    apk.writestr(f'lib/{name}/libapp.so', b'\0'.join([b'code', *map(str.encode, servers), b'code']))
            return path
        release.serves(built(PRODUCTION), PRODUCTION)
        for servers in ((), (DEVELOPMENT,), (PRODUCTION, DEVELOPMENT), ('nothing',)):
            with self.subTest(servers), self.assertRaises(release.Problem):
                release.serves(built(*servers), PRODUCTION)


if __name__ == '__main__':
    unittest.main()

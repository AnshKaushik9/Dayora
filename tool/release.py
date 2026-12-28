"""Prepares a release of Dayora on this computer. It publishes nothing.

    python tool/release.py check   --first | --previous FILE
    python tool/release.py prepare --first | --previous FILE --notes FILE
    python tool/release.py verify  FOLDER

The steps around it: docs/RELEASE_WORKFLOW.md. Public values come from
config/release.json, credentials only from the environment:

    DAYORA_KEYSTORE, DAYORA_KEYSTORE_PASSWORD, DAYORA_KEY_ALIAS,
    DAYORA_KEY_PASSWORD      signs the APK
    DAYORA_UPDATE_KEY, DAYORA_UPDATE_KEY_PASSWORD
                             signs the update manifest, another key

With --test the result is for a local server and marked as such. Only then may
the package be debuggable and the repository a server on this computer.

An official release talks to the production server only. Address and keys must
not be those of config/dayora.dev.local.json, and the finished APK is searched
for the server it really uses.
"""
import argparse
import base64
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = 'com.dayora.app'
APK, MANIFEST = 'Dayora.apk', 'dayora-update.json'
DEVELOPMENT = ROOT / 'config/dayora.dev.local.json'
SERVER = r'https://([a-z0-9]{20})\.supabase\.co'
DEBUG_NAMES = ('CN=Android Debug',)


class Problem(Exception):
    """Something that must not be released."""


def need(ok, text):
    if not ok:
        raise Problem(text)


# --- Tools -----------------------------------------------------------------

def run(*command, data=None):
    done = subprocess.run([str(c) for c in command], input=data, capture_output=True)
    if done.returncode:
        # The first lines say what is wrong. No command here prints a password.
        raise Problem(f'{Path(str(command[0])).stem}: '
                      + (done.stderr or done.stdout).decode(errors='replace').strip()[:400])
    return done.stdout


def sdk_tool(name):
    home = os.environ.get('ANDROID_HOME')
    if not home:
        text = (ROOT / 'android/local.properties').read_text()
        home = re.search(r'^sdk\.dir=(.*)$', text, re.M)[1].replace('\\\\', '\\').replace('\\:', ':')
    version = re.search(r'buildToolsVersion = "([^"]+)"',
                        (ROOT / 'android/app/build.gradle.kts').read_text())[1]
    for end in ('', '.exe', '.bat'):
        tool = Path(home, 'build-tools', version, name + end)
        if tool.is_file():
            return tool
    raise Problem(f'{name} is missing in the Android SDK {version}')


def openssl():
    tool = shutil.which('openssl') or 'C:/Program Files/Git/usr/bin/openssl.exe'
    need(Path(tool).is_file(), 'openssl is missing. Git for Windows brings it along.')
    return tool


# --- Keys and signatures ---------------------------------------------------

def outside(path, what):
    """Credentials must not lie where they could be committed."""
    need(path, f'{what} is not set')
    path = Path(path).resolve()
    need(path.is_file(), f'{what} names no file')
    need(ROOT not in path.parents or ROOT / 'build' in path.parents,
         f'{what} lies inside the repository. Keep it outside.')
    return path


def password_args(option, name):
    return [option, f'env:{name}'] if os.environ.get(name) else []


def public_key(private):
    der = run(openssl(), 'pkey', '-in', private, '-pubout', '-outform', 'DER',
              *password_args('-passin', 'DAYORA_UPDATE_KEY_PASSWORD'))
    text = run(openssl(), 'pkey', '-pubin', '-inform', 'DER', '-noout', '-text', data=der)
    need(b'prime256v1' in text or b'P-256' in text, 'The update key is not a P-256 key')
    return base64.b64encode(der).decode()


def authentic(manifest, signature, key):
    with tempfile.TemporaryDirectory() as folder:
        public, signed = Path(folder, 'key.der'), Path(folder, 'signature')
        public.write_bytes(base64.b64decode(key))
        signed.write_bytes(signature)
        return subprocess.run(
            [openssl(), 'dgst', '-sha256', '-verify', str(public), '-keyform', 'DER',
             '-signature', str(signed)], input=manifest, capture_output=True).returncode == 0


# --- What is about to be released -------------------------------------------

def config(path):
    path = Path(path)
    need(path.is_file(), f'{path} is missing. Copy config/release.example.json and fill it in.')
    row = json.loads(path.read_text(encoding='utf-8'))
    need(re.fullmatch(r'[0-9a-f]{64}', row['signingCertificateSha256'].replace(':', '').lower()),
         'signingCertificateSha256 is not filled in')
    need(re.fullmatch(r'[A-Za-z0-9+/]{80,}={0,2}', row['updatePublicKey']), 'updatePublicKey is not filled in')
    row['signingCertificateSha256'] = row['signingCertificateSha256'].replace(':', '').lower()
    return row


def separate(values, defines, development=DEVELOPMENT):
    """Production shares neither its server nor a key with development."""
    server = values.get('server', '')
    need(re.fullmatch(SERVER, server), 'server is not filled in')
    dev = json.loads(development.read_text(encoding='utf-8')) if development.is_file() else {}
    need(server != dev.get('SUPABASE_URL'), 'server is the development project')
    if defines:
        wanted = json.loads(Path(defines).read_text(encoding='utf-8'))
        need(wanted.get('SUPABASE_URL') == server, f'{Path(defines).name} is for another server than config/release.json')
        for name in wanted:
            need(not wanted[name] or wanted[name] != dev.get(name), f'{name} is the one of the development project')


def serves(path, server):
    """The compiled app knows the production server and no other one."""
    with zipfile.ZipFile(path) as apk:
        code = [apk.read(name) for name in apk.namelist() if name.endswith('/libapp.so')]
    need(code, 'The APK contains no release build of the app')
    for part in code:
        found = {f'https://{m.decode()}.supabase.co' for m in re.findall(SERVER.encode(), part)}
        need(found == {server}, 'The APK is not built for the server of config/release.json alone')


def source(values, test):
    """The version and addresses in the source, compared with the configuration."""
    version = re.search(r'^version: (\d+\.\d+\.\d+)\+(\d+)$',
                        (ROOT / 'pubspec.yaml').read_text(encoding='utf-8'), re.M)
    need(version, 'pubspec.yaml has no version like 1.0.0+1')
    gradle = (ROOT / 'android/app/build.gradle.kts').read_text(encoding='utf-8')
    need(f'applicationId = "{APP}"' in gradle, f'The application ID is not {APP}')
    if test:
        need(re.fullmatch(r'http://127\.0\.0\.1:\d+(/\S+)?', values['repository']), 'A test needs a server on 127.0.0.1')
        return version[1], int(version[2])
    need(re.fullmatch(r'https://github\.com/[\w.-]+/[\w.-]+', values['repository'])
         and 'YOUR-' not in values['repository'], 'repository is not filled in')
    separate(values, None)
    links = (ROOT / 'lib/core/links.dart').read_text(encoding='utf-8')

    def link(name):
        found = re.search(rf"static const {name} =\s*((?:'[^']*'\s*)+);", links)
        need(found, f'links.dart has no {name}')
        return ''.join(re.findall(r"'([^']*)'", found[1]))
    for name, wanted in (('repositoryUrl', values['repository']),
                         ('_releaseManifestUrl', f"{values['repository']}/releases/latest/download/{MANIFEST}"),
                         ('_releasePublicKey', values['updatePublicKey'])):
        need(link(name) == wanted, f'lib/core/links.dart: {name} is not {wanted}')
    for name in ('termsOfServiceUrl', 'privacyPolicyUrl'):
        if not link(name).startswith('https://'):
            print(f'  Note: {name} is still empty. The app says so.')
    return version[1], int(version[2])


def order(name):
    return tuple(int(part) for part in name.split('.'))


def progress(name, code, args, values):
    """Android only installs a higher version code, so it has to grow."""
    if args.first:
        need(code >= 1, 'The version code starts at 1')
        return
    row, _ = read(Path(args.previous), values['updatePublicKey'])
    need(code > row['versionCode'],
         f"Version code {code} is not higher than {row['versionCode']} of the last release")
    need(order(name) > order(row['versionName']),
         f"Version {name} is not higher than {row['versionName']} of the last release")


def package(path):
    """What Android will read from the file."""
    text = run(sdk_tool('aapt2'), 'dump', 'badging', path).decode(errors='replace')
    head = re.search(r"package: name='([^']*)' versionCode='(\d*)' versionName='([^']*)'", text)
    need(head, 'The APK cannot be read')
    signed = subprocess.run([str(sdk_tool('apksigner')), 'verify', '--print-certs', '--min-sdk-version', '26',
                             str(path)], capture_output=True, text=True, errors='replace')
    certs = re.findall(r'certificate SHA-256 digest: ([0-9a-f]{64})', signed.stdout) if not signed.returncode else []
    return {
        'id': head[1], 'code': int(head[2] or 0), 'name': head[3],
        'minimumSdk': int(re.search(r"(?:minSdkVersion|sdkVersion):'(\d+)'", text)[1]),
        'debuggable': 'application-debuggable' in text or 'testOnly=' in text,
        'certificates': sorted(set(certs)),
        'debugKey': any(name in signed.stdout for name in DEBUG_NAMES),
    }


def sign_apk(path, folder):
    keystore = outside(os.environ.get('DAYORA_KEYSTORE'), 'DAYORA_KEYSTORE')
    for name in ('DAYORA_KEYSTORE_PASSWORD', 'DAYORA_KEY_ALIAS'):
        need(os.environ.get(name), f'{name} is not set')
    aligned, signed = folder / 'aligned.apk', folder / 'signed.apk'
    run(sdk_tool('zipalign'), '-P', '16', '-f', '4', path, aligned)
    run(sdk_tool('apksigner'), 'sign', '--ks', keystore, '--ks-key-alias', os.environ['DAYORA_KEY_ALIAS'],
        '--ks-pass', 'env:DAYORA_KEYSTORE_PASSWORD',
        '--key-pass', 'env:DAYORA_KEY_PASSWORD' if os.environ.get('DAYORA_KEY_PASSWORD')
        else 'env:DAYORA_KEYSTORE_PASSWORD',
        '--v4-signing-enabled', 'false', '--out', signed, aligned)
    aligned.unlink()
    return signed


def notes(path):
    lines = Path(path).read_text(encoding='utf-8').splitlines()
    found = [line[2:].strip() for line in lines if line.startswith('- ')]
    need(1 <= len(found) <= 20 and all(0 < len(n) <= 300 for n in found),
         'The notes need 1 to 20 lines like "- What changed", up to 300 characters each')
    return found


# --- The manifest -----------------------------------------------------------

def read(path, key):
    """The manifest in a published file, after its signature was checked."""
    row = json.loads(path.read_text(encoding='utf-8'))
    need(row.get('format') == 1, f'{path.name}: unknown format')
    raw = base64.b64decode(row['manifest'])
    need(authentic(raw, base64.b64decode(row['signature']), key), f'{path.name}: the signature is not valid')
    return json.loads(raw), raw


def stamp(moment):
    return moment.strftime('%Y-%m-%dT%H:%M:%SZ')


def checked(info, values, test):
    need(info['id'] == APP, f"The APK is {info['id']}, not {APP}")
    need(info['certificates'] == [values['signingCertificateSha256']],
         'The APK is not signed with the certificate of config/release.json')
    if not test:
        need(not info['debuggable'], 'The APK is a debug or test build')
        need(not info['debugKey'], 'The APK is signed with the Android debug key')


def verify(folder, values, test):
    """Checks a finished folder from nothing but its files and public values."""
    row, _ = read(folder / MANIFEST, values['updatePublicKey'])
    apk = folder / APK
    info = package(apk)
    checked(info, values, test)
    need((info['name'], info['code'], info['minimumSdk'])
         == (row['versionName'], row['versionCode'], row['apk']['minimumSdk']), 'APK and manifest differ')
    need(row['applicationId'] == APP and row['channel'] == 'stable', 'The manifest is not for a stable Dayora')
    need(row['apk']['url'] == f"{values['repository']}/releases/download/v{info['name']}/{APK}",
         'The address of the APK is not the one of this version')
    if not test:
        serves(apk, values['server'])
    need(row['apk']['size'] == apk.stat().st_size, 'The size of the APK differs')
    need(row['apk']['sha256'] == hashlib.sha256(apk.read_bytes()).hexdigest(), 'The checksum of the APK differs')
    need(row['expires'] > stamp(datetime.datetime.now(datetime.timezone.utc)), 'The manifest has expired')
    return row


def prepare(args, values):
    wanted = source(values, args.test)
    listed = notes(args.notes)
    key = outside(os.environ.get('DAYORA_UPDATE_KEY'), 'DAYORA_UPDATE_KEY')
    need(public_key(key) == values['updatePublicKey'], 'DAYORA_UPDATE_KEY does not belong to updatePublicKey')
    need(args.priority != 'required' or args.reason, 'A required update needs --reason security or compatibility')
    if not args.test:
        progress(*wanted, args, values)
    if args.apk:
        built = Path(args.apk)
    else:
        print('  Building the release APK…')
        flutter = shutil.which('flutter')
        need(flutter, 'flutter is not on the path. Run scripts/Use-DayoraEnvironment.ps1 first.')
        need(args.defines, 'A build needs --defines FILE with the public server configuration')
        separate(values, args.defines)
        # Kotlin's incremental build fails when project and packages are on different drives.
        run(flutter, 'build', 'apk', '--release', f'--dart-define-from-file={args.defines}',
            '--android-project-arg=kotlin.incremental=false')
        built = ROOT / 'build/app/outputs/flutter-apk/app-release.apk'
    with tempfile.TemporaryDirectory(dir=ROOT / 'build') as temporary:
        work = Path(temporary)
        if not package(built)['certificates']:
            print('  Signing the APK…')
            built = sign_apk(built, work)
        info = package(built)
        checked(info, values, args.test)
        if args.test:
            progress(info['name'], info['code'], args, values)
        else:
            need((info['name'], info['code']) == wanted, 'The APK has another version than pubspec.yaml')
        need(1 <= args.minimum <= info['code'], '--minimum is higher than this version')
        now = datetime.datetime.now(datetime.timezone.utc)
        data = built.read_bytes()
        manifest = json.dumps({
            'format': 1, 'applicationId': APP, 'channel': 'stable',
            'versionName': info['name'], 'versionCode': info['code'], 'minimumVersionCode': args.minimum,
            'released': stamp(now), 'expires': stamp(now + datetime.timedelta(days=args.days)),
            'priority': args.priority, 'reason': args.reason, 'notes': listed,
            'apk': {
                'url': f"{values['repository']}/releases/download/v{info['name']}/{APK}",
                'size': len(data), 'sha256': hashlib.sha256(data).hexdigest(), 'minimumSdk': info['minimumSdk'],
            },
        }, ensure_ascii=False, indent=2).encode()
        signature = run(openssl(), 'dgst', '-sha256', '-sign', key,
                        *password_args('-passin', 'DAYORA_UPDATE_KEY_PASSWORD'), data=manifest)
        folder = Path(args.out) / (('TEST-ONLY-' if args.test else '') + 'v' + info['name'])
        need(not folder.exists(), f'{folder} exists already. A finished release is never overwritten.')
        done = work / 'release'
        done.mkdir()
        shutil.copyfile(built, done / APK)
        (done / MANIFEST).write_text(json.dumps({
            'format': 1, 'manifest': base64.b64encode(manifest).decode(),
            'signature': base64.b64encode(signature).decode(),
        }, indent=2) + '\n', encoding='utf-8')
        (done / 'RELEASE_NOTES.md').write_text(
            f"# Dayora {info['name']}\n\n" + '\n'.join(f'- {n}' for n in listed)
            + f"\n\nSHA-256 of `{APK}`: `{hashlib.sha256(data).hexdigest()}`\n", encoding='utf-8')
        # Only a folder that passes as a whole gets its name.
        row = verify(done, values, args.test)
        folder.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(done, folder)
    print(json.dumps(row, ensure_ascii=False, indent=2))
    print(f"\nReady, not published: {folder}\nTag: v{info['name']}   Files: {APK}, {MANIFEST}")
    if args.test:
        print('TEST ONLY. Not for distribution.')


def main():
    sys.stdout.reconfigure(encoding='utf-8')
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    for name in ('check', 'prepare', 'verify'):
        command = commands.add_parser(name)
        command.add_argument('--config', default=ROOT / 'config/release.json')
        command.add_argument('--test', action='store_true', help='for a server on this computer')
        if name == 'verify':
            command.add_argument('folder')
            continue
        last = command.add_mutually_exclusive_group(required=True)
        last.add_argument('--first', action='store_true', help='there is no release yet')
        last.add_argument('--previous', help=f'{MANIFEST} of the last release')
        if name == 'prepare':
            command.add_argument('--notes', required=True, help='text file with one "- change" per line')
            command.add_argument('--apk', help='a finished APK instead of a new build')
            command.add_argument('--defines', help='public server configuration for the build')
            command.add_argument('--priority', choices=['optional', 'recommended', 'required'], default='optional')
            command.add_argument('--reason', choices=['security', 'compatibility'])
            command.add_argument('--minimum', type=int, default=1, help='older version codes must update')
            command.add_argument('--days', type=int, default=180, help='how long it may require something')
            command.add_argument('--out', default=ROOT / 'build/release')
    args = parser.parse_args()
    try:
        values = config(args.config)
        if args.command == 'verify':
            row = verify(Path(args.folder), values, args.test)
            print(f"Valid: Dayora {row['versionName']} ({row['versionCode']}), until {row['expires']}")
        elif args.command == 'check':
            name, code = source(values, args.test)
            progress(name, code, args, values)
            print(f'Ready to build: Dayora {name} ({code})')
        else:
            prepare(args, values)
    except Problem as problem:
        sys.exit(f'Stopped: {problem}')


if __name__ == '__main__':
    main()

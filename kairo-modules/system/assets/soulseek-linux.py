#!/usr/bin/env python3
"""Start KAIRO's private, per-profile Soulseek client on Linux."""

import argparse
import contextlib
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import platform
import re
import secrets
import select
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import zipfile

VERSION = '0.26.2'
DIGESTS = {
    'x64': '53102e91e0123f62d17627d5e02a24d9dcd08a165e75182c0f1d76d087510f37',
    'arm64': 'b8acb302df08f7751f2068c779380dec136882adb5af82a081cd0ead8f028a51',
    'arm': '3b15a089d8ed207f2d4ba334972becd8ac3594c7bcdfab200bcaee0a0fa6603d',
    'musl-x64': '86fa387eb9c7bd3a18e6017be8cdca38d9da532eab3b9a37d65e9229f991e818',
    'musl-arm64': '6a3e99b484aa49e49a68827aafef64d8d332e445b35774988c86dfb9aa555c06',
    'musl-arm': 'b7239883fcb637cb85e153bda67c0fbe1e2132528fee6a1a3ac8736360fdf2a3',
}
PROMPTS = {
    'en': ('Connect to Soulseek', 'Use your Soulseek login, or choose a username and password if you are new.', 'Username', 'Password',
           'Your desktop keyring is unavailable. Save this sign-in in private storage for your Linux account?',
           'Enter both your Soulseek username and password.'),
    'ja': ('Soulseek に接続', 'お持ちのアカウントを使用するか、初めての場合はユーザー名とパスワードを選んでください。', 'ユーザー名', 'パスワード',
           'デスクトップのキーリングを使用できません。この Linux ユーザーの専用領域に保存しますか？',
           'Soulseek のユーザー名とパスワードを入力してください。'),
    'pt': ('Conectar ao Soulseek', 'Use seu login do Soulseek ou escolha um usuário e uma senha na primeira vez.', 'Usuário', 'Senha',
           'O chaveiro está indisponível. Salvar este login no armazenamento privado do seu usuário Linux?',
           'Digite seu usuário e sua senha do Soulseek.'),
}
# The app consumes only these status codes. Never print credentials or subprocess output.
CANCELLED, SIGN_IN_REQUIRED, START_FAILED, LOGIN_FAILED, BUSY, INSTALL_FAILED, NO_DIALOG = range(2, 9)
NO_ICU = 9
DOWNLOADS_ACTIVE, BAD_FOLDER, FOLDER_FAILED = range(10, 13)
TRANSFERS_ACTIVE, SIGN_OUT_FAILED = 18, 19
SIGN_IN_INPUT_FAILED = 20
API_UNAVAILABLE = 21
HTTP = urllib.request.build_opener(urllib.request.ProxyHandler({}))


class StopSetup(Exception):
    def __init__(self, code):
        self.code = code


@contextlib.contextmanager
def lock(path, nonblocking=False):
    with path.open('a') as file:
        try:
            fcntl.flock(file, fcntl.LOCK_EX | (fcntl.LOCK_NB if nonblocking else 0))
        except BlockingIOError:
            raise StopSetup(BUSY) from None
        yield


def save_private(path, text):
    with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=path.parent, delete=False) as file:
        temp = Path(file.name)
        try:
            file.write(text)
            file.close()
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)


def run_dialog(command):
    return subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          stdin=subprocess.DEVNULL, encoding='utf-8')


def read_sign_in(labels):
    title, message, user_label, pass_label, _, required = labels
    zenity, kdialog = shutil.which('zenity'), shutil.which('kdialog')
    if not (zenity or kdialog):
        raise StopSetup(NO_DIALOG)
    while True:
        if zenity:
            separator = '\x1f'
            result = run_dialog([zenity, '--forms', '--title', title, '--text', message,
                                 '--add-entry', user_label, '--add-password', pass_label,
                                 '--separator', separator, '--ok-label', title])
            if result.returncode != 0:
                raise StopSetup(CANCELLED if result.returncode == 1 else NO_DIALOG)
            user, _, password = result.stdout.removesuffix('\n').partition(separator)
        else:
            result = run_dialog([kdialog, '--title', title, '--inputbox', message + '\n\n' + user_label])
            if result.returncode != 0:
                raise StopSetup(CANCELLED if result.returncode == 1 else NO_DIALOG)
            user = result.stdout.removesuffix('\n')
            result = run_dialog([kdialog, '--title', title, '--password', pass_label])
            if result.returncode != 0:
                raise StopSetup(CANCELLED if result.returncode == 1 else NO_DIALOG)
            password = result.stdout.removesuffix('\n')
        if user.strip() and password and '\0' not in user + password:
            return user.strip(), password
        message = required


def read_in_player_sign_in(request, root):
    ready = request.with_name(request.name + '.ready')
    try:
        with tempfile.TemporaryDirectory(prefix='kairo-soulseek-signin-', dir=root) as directory:
            pipe = Path(directory) / 'credentials'
            os.mkfifo(pipe, 0o600)
            # Keep a reader present before publishing the endpoint.
            fd = os.open(pipe, os.O_RDWR | os.O_NONBLOCK)
            try:
                save_private(ready, str(pipe))
                deadline = time.monotonic() + 12
                data = b''
                while b'\n' not in data and len(data) < 2048:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0 or not select.select([fd], [], [], remaining)[0]:
                        raise StopSetup(SIGN_IN_INPUT_FAILED)
                    data += os.read(fd, 2048 - len(data))
            finally:
                os.close(fd)
        line, separator, trailing = data.partition(b'\n')
        if not separator or trailing:
            raise StopSetup(SIGN_IN_INPUT_FAILED)
        login = json.loads(line)
        username, password = login['username'].strip(), login['password']
        if not username or not password or len(username) > 255 or len(password) > 255 or re.search(r'[\x00-\x1f\x7f]', username + password):
            raise StopSetup(SIGN_IN_INPUT_FAILED)
        return username, password
    except (OSError, ValueError, TypeError, AttributeError, KeyError):
        raise StopSetup(SIGN_IN_INPUT_FAILED) from None
    finally:
        ready.unlink(missing_ok=True)


def keyring(action, profile, password=None):
    tool = shutil.which('secret-tool')
    if not tool:
        return None
    args = [tool, action]
    if action == 'store':
        args.append('--label=KAIRO Soulseek')
    try:
        result = subprocess.run(args + ['application', 'kairo-soulseek', 'profile', profile],
                                input=password, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                encoding='utf-8', timeout=25)
        if result.returncode == 0:
            # secret-tool prints one terminating newline.
            return result.stdout.removesuffix('\n') if action == 'lookup' else True
    except (OSError, subprocess.TimeoutExpired):
        pass
    return None


def offer_private_storage(labels):
    title, _, _, _, prompt, _ = labels
    tool = shutil.which('zenity')
    if tool:
        args = [tool, '--question', '--title', title, '--text', prompt]
    else:
        tool = shutil.which('kdialog')
        if not tool:
            return False
        args = [tool, '--title', title, '--yesno', prompt]
    return run_dialog(args).returncode == 0


def install_backend(root, marker=None):
    arch = {'x86_64': 'x64', 'aarch64': 'arm64', 'armv7l': 'arm'}.get(platform.machine())
    if not arch:
        raise StopSetup(INSTALL_FAILED)
    if any(Path('/lib').glob('ld-musl-*.so.1')):
        arch = 'musl-' + arch
    executable = root / f'slskd-{VERSION}-{arch}' / 'slskd'
    try:
        with lock(root / 'install.lock'):
            if executable.is_file() and os.access(executable, os.X_OK):
                return executable
            with tempfile.TemporaryDirectory(dir=root) as workspace:
                stage = Path(workspace)
                archive = stage / 'slskd.zip'
                if marker:
                    with contextlib.suppress(OSError):
                        save_private(marker, 'download:' + stage.name)
                url = f'https://github.com/slskd/slskd/releases/download/{VERSION}/slskd-{VERSION}-linux-{arch}.zip'
                subprocess.run(['curl', '--disable', '--silent', '--fail', '--location',
                                '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', '15',
                                '--max-time', '1200', '--speed-limit', '1024', '--speed-time', '60',
                                '--retry', '2', '--retry-max-time', '180',
                                '--output', str(archive), url], check=True,
                               stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                digest = hashlib.sha256()
                with archive.open('rb') as file:
                    for block in iter(lambda: file.read(1024 * 1024), b''):
                        digest.update(block)
                if digest.hexdigest() != DIGESTS[arch]:
                    raise StopSetup(INSTALL_FAILED)
                files = stage / 'extracted'
                with zipfile.ZipFile(archive) as release:
                    release.extractall(files)
                binary = files / 'slskd'
                binary.chmod(0o700)
                files.rename(executable.parent)
    except (OSError, subprocess.SubprocessError, zipfile.BadZipFile):
        raise StopSetup(INSTALL_FAILED) from None
    return executable


def free_port():
    with socket.socket() as server:
        server.bind(('127.0.0.1', 0))
        return server.getsockname()[1]


def available_port(port):
    with socket.socket() as server:
        try:
            server.bind(('127.0.0.1', port))
        except OSError as error:
            if error.errno in (errno.EADDRINUSE, errno.EACCES):
                return False
            raise
        return True


def local_api(port, key, endpoint, payload=None, method=None):
    request = urllib.request.Request(f'http://127.0.0.1:{port}/api/v0/{endpoint}', data=payload,
                                     method=method, headers={'X-API-Key': key, 'Content-Type': 'application/json'})
    with HTTP.open(request, timeout=5) as response:
        return None if response.status == 204 else json.load(response)


def server_state(port, key):
    if not port or not key:
        return None
    try:
        state = local_api(port, key, 'server')
        return state if isinstance(state, dict) else None
    except (OSError, ValueError):
        return None


def download_folder_yaml(raw, selected):
    lines = raw.splitlines(keepends=True)
    # The service's example file and its ordinary block mapping are editable.
    # Leave other YAML syntax alone rather than changing unrelated options.
    headings = [i for i, line in enumerate(lines) if re.match(r'''^(?:directories|"directories"|'directories')\s*:''', line)]
    if len(headings) > 1 or any(re.match(r'^\s*(?:---|\.\.\.)\s*(?:#.*)?$', line) for line in lines):
        raise StopSetup(FOLDER_FAILED)
    eol = '\r\n' if '\r\n' in raw else '\n'
    indent = '  '
    if not headings:
        return raw.rstrip('\r\n') + eol * 2 + 'directories:' + eol + indent + 'downloads: ' + json.dumps(selected) + eol
    start = headings[0]
    if not re.fullmatch(r'directories:\s*(?:#[^\r\n]*)?\r?\n?', lines[start]):
        raise StopSetup(FOLDER_FAILED)
    if not lines[start].endswith('\n'):
        lines[start] += eol
    end = next((i for i in range(start+1, len(lines)) if re.match(r'^\S', lines[i]) and not lines[i].startswith('#')), len(lines))
    children = [i for i in range(start+1, end) if lines[i].strip() and not lines[i].lstrip().startswith('#')]
    if children:
        indent = re.match(r'^ *', lines[children[0]]).group()
        if not indent or not all(re.match(r'^ +[\w-]+\s*:', lines[i]) for i in children):
            raise StopSetup(FOLDER_FAILED)
    entries = [i for i in children if re.match(r'^ +downloads\s*:', lines[i])]
    if len(entries) > 1 or any(not lines[i].startswith(indent) or lines[i][len(indent):].startswith(' ') for i in children):
        raise StopSetup(FOLDER_FAILED)
    line = indent + 'downloads: ' + json.dumps(selected) + eol
    if entries:
        lines[entries[0]] = line
    else:
        lines.insert(start+1, line)
    return ''.join(lines)


def configure_download_folder(port, key, yaml_file, selected):
    try:
        folder = Path(selected)
        if not folder.is_absolute() or not folder.is_dir() or any(ord(ch) < 32 for ch in selected):
            raise StopSetup(BAD_FOLDER)
        folder = folder.resolve(strict=True)
        with tempfile.TemporaryFile(dir=folder):
            pass
    except (OSError, ValueError):
        raise StopSetup(BAD_FOLDER) from None
    current = local_api(port, key, 'options')['directories']['downloads']
    if Path(current) == folder:
        return
    users = local_api(port, key, 'transfers/downloads')
    if not isinstance(users, list):
        raise StopSetup(FOLDER_FAILED)
    if any('Completed' not in transfer['state'].split(', ') or transfer.get('nextAttemptAt')
           for user in users for directory in user['directories'] for transfer in directory['files']):
        raise StopSetup(DOWNLOADS_ACTIVE)
    old = yaml_file.read_bytes().decode('utf-8')
    updated = download_folder_yaml(old, str(folder))
    save_private(yaml_file, updated)
    applied = False
    try:
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            if Path(local_api(port, key, 'options')['directories']['downloads']) == folder:
                applied = True
                return
            time.sleep(.25)
        raise StopSetup(FOLDER_FAILED)
    finally:
        if not applied:
            save_private(yaml_file, old)


SHARE_MARKER = '# KAIRO shared folder'


def shared_folder_yaml(raw, selected):
    lines = raw.splitlines(keepends=True)
    eol = '\r\n' if '\r\n' in raw else '\n'
    if any(re.match(r'^\s*(?:---|\.\.\.)\s*(?:#.*)?$', line) for line in lines):
        raise StopSetup(13)

    def entry(first, end, indent, name):
        matches = [i for i in range(first, end)
                   if re.match(rf'^{indent}(?:{name}|"{name}"|\'{name}\')\s*:', lines[i])]
        if len(matches) > 1:
            raise StopSetup(13)
        return matches[0] if matches else None

    def end_of(start, end, indent):
        return next((i for i in range(start + 1, end)
                     if lines[i].strip() and not lines[i].lstrip().startswith('#')
                     and len(lines[i]) - len(lines[i].lstrip(' ')) <= indent), end)

    header = entry(0, len(lines), '', 'shares')
    added = '    - ' + json.dumps(selected) + ' ' + SHARE_MARKER + eol if selected else ''
    if header is None:
        if not selected:
            return raw, None
        return raw.rstrip('\r\n') + eol * 2 + 'shares:' + eol + '  directories:' + eol + added, None
    if not re.fullmatch(r'shares:\s*(?:#[^\r\n]*)?\r?\n?', lines[header]):
        raise StopSetup(13)
    end = end_of(header, len(lines), 0)
    child = next((lines[i] for i in range(header+1, end)
                  if lines[i].strip() and not lines[i].lstrip().startswith('#')), '  ')
    indent = re.match(r'^ +', child)
    if not indent:
        raise StopSetup(13)
    indent = indent[0]
    index = entry(header+1, end, indent, 'directories')
    added = indent + '  - ' + json.dumps(selected) + ' ' + SHARE_MARKER + eol if selected else ''
    if index is None:
        if not selected:
            return raw, None
        lines[header] = lines[header].rstrip('\r\n') + eol
        lines[header+1:header+1] = [indent + 'directories:' + eol, added]
        return ''.join(lines), None
    value = re.fullmatch(r' *(?:directories): *(\[\])? *(#[^\r\n]*)?\r?\n?', lines[index])
    if not value:
        raise StopSetup(13)
    end = end_of(index, end, len(indent))
    owned = None
    for i in range(index+1, end):
        if lines[i].rstrip().endswith(SHARE_MARKER):
            match = re.fullmatch(r' +-[ ]+("(?:[^"\\]|\\.)*") +# KAIRO shared folder\s*', lines[i])
            if owned is not None or not match:
                raise StopSetup(13)
            owned = (i, json.loads(match[1]))
        elif lines[i].strip() and not re.match(r'^\s*(?:#|- )', lines[i]):
            raise StopSetup(13)
    if owned:
        index = owned[0]
        lines[index:index+1] = [re.match(r'^ +', lines[index])[0] + added.lstrip(' ')] if added else []
    elif selected:
        existing = next((re.match(r'^ +(?=- )', lines[i]) for i in range(index+1, end)
                         if lines[i].strip().startswith('- ')), None)
        lines[index] = indent + 'directories:' + (' ' + value[2] if value[2] else '') + eol
        lines[index+1:index+1] = [(existing[0] + added.lstrip(' ')) if existing else added]
    return ''.join(lines), owned[1] if owned else None


def configure_shared_folder(port, key, yaml_file, selected, config):
    if selected:
        folder = Path(selected)
        if not folder.is_absolute() or any(ord(ch) < 32 for ch in selected):
            raise StopSetup(14)
        try:
            folder = folder.resolve(strict=True)
            if any(folder == private or folder in private.parents for private in (config, yaml_file.parent)):
                raise StopSetup(14)
            with os.scandir(folder):
                pass
        except OSError:
            raise StopSetup(14) from None
        selected = str(folder)
    old = yaml_file.read_bytes().decode('utf-8')
    updated, prior = shared_folder_yaml(old, selected)
    configured = local_api(port, key, 'options')['shares'].get('directories') or []
    if selected in configured and selected != prior:
        raise StopSetup(15)
    expected = [value for value in configured if value != prior]
    if selected:
        expected.append(selected)
    if old != updated:
        applied = False
        try:
            save_private(yaml_file, updated)
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                active = local_api(port, key, 'options')['shares'].get('directories') or []
                if sorted(active) == sorted(expected):
                    applied = True
                    break
                time.sleep(.25)
            if not applied:
                raise StopSetup(13)
        finally:
            if not applied:
                save_private(yaml_file, old)
    return selected


def reserve_download_folder(root, name):
    # Reserve before submitting, since the destination can stay empty while queued.
    if not root.is_absolute() or not isinstance(name, str) or not 0 < len(name) <= 160 \
            or re.search(r'[\x00-\x1f<>:"/\\|?*]|[. ]$', name):
        raise StopSetup(16)
    for index in range(1, 1001):
        candidate = name if index == 1 else f'{name} ({index})'
        folder = root / candidate
        try:
            folder.mkdir()
            return folder
        except FileExistsError:
            continue
        except OSError:
            raise StopSetup(16) from None
    raise StopSetup(16)


def start_backend(executable, directory, port, key, username, password, errors):
    env = {name: value for name, value in os.environ.items() if not name.startswith('SLSKD_')}
    env.update(SLSKD_API_KEY='cidr=127.0.0.1/32;' + key, SLSKD_USERNAME='kairo',
               SLSKD_PASSWORD=secrets.token_hex(24), SLSKD_SLSK_USERNAME=username,
               SLSKD_SLSK_PASSWORD=password, SLSKD_SLSK_LISTEN_PORT=str(free_port()))
    return subprocess.Popen([str(executable), '--app-dir', str(directory),
                             '--http-ip-address', '127.0.0.1', '--http-port', str(port),
                             '--no-https', '--headless', '--no-version-check'],
                            cwd=executable.parent, env=env, start_new_session=True,
                            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=errors)


def wait_for_login(process, port, key, errors):
    # A cold start can scan all shares before the API starts listening.
    starting = process is not None
    deadline = time.monotonic() + (300 if starting else 30)
    while time.monotonic() < deadline:
        if process is not None and process.poll() is not None:
            errors.seek(0)
            if b"Couldn't find a valid ICU package" in errors.read(8192):
                raise StopSetup(NO_ICU)
            raise StopSetup(START_FAILED)
        state = server_state(port, key)
        if starting and state is not None:
            starting = False
            deadline = time.monotonic() + 30
        if state and state.get('isLoggedIn'):
            return state
        time.sleep(0.3)
    raise StopSetup(START_FAILED if starting else LOGIN_FAILED)


def owned_backend(root, directory, port):
    # Existing installations did not record a PID. Match the executable and
    # the exact arguments used by our launcher before signaling a process.
    root = root.resolve()
    directory = directory.resolve()
    api_args = [b'--http-ip-address', b'127.0.0.1', b'--http-port', str(port).encode()]
    for process in Path('/proc').iterdir():
        if not process.name.isdigit():
            continue
        try:
            if process.stat().st_uid != os.getuid():
                continue
            exe = (process / 'exe').resolve(strict=True)
            if exe.name != 'slskd' or exe.parent.parent != root or not exe.parent.name.startswith('slskd-'):
                continue
            args = (process / 'cmdline').read_bytes().split(b'\0')
            if args[1:2] == [b'--app-dir'] and args[3:7] == api_args and Path(os.fsdecode(args[2])).resolve() == directory:
                return int(process.name)
        except OSError:
            continue
    return None


def sign_out(root, directory, profile, settings, settings_file, port, key):
    try:
        pid = owned_backend(root, directory, port)
        if pid is not None:
            for direction in ('downloads', 'uploads'):
                users = local_api(port, key, f'transfers/{direction}')
                if not isinstance(users, list):
                    raise StopSetup(SIGN_OUT_FAILED)
                if any('Completed' not in transfer['state'].split(', ') or transfer.get('nextAttemptAt')
                       for user in users for folder in user['directories'] for transfer in folder['files']):
                    raise StopSetup(TRANSFERS_ACTIVE)
            download_dir = local_api(port, key, 'options')['directories']['downloads']
            if isinstance(download_dir, str) and PurePosixPath(download_dir).is_absolute():
                settings = {**settings, 'download_dir': download_dir}
            local_api(port, key, 'server', b'"KAIRO signed out"', method='DELETE')
            if owned_backend(root, directory, port) == pid:
                os.kill(pid, signal.SIGTERM)
            deadline = time.monotonic() + 5
            while owned_backend(root, directory, port) == pid:
                if time.monotonic() >= deadline:
                    raise StopSetup(SIGN_OUT_FAILED)
                time.sleep(.1)
        elif server_state(port, key) is not None:
            raise StopSetup(SIGN_OUT_FAILED)

        credentials = directory / 'login.json'
        if credentials.exists():
            saved = json.loads(credentials.read_text('utf-8'))
            if saved.get('username') and not saved.get('password') and not keyring('clear', profile):
                raise StopSetup(SIGN_OUT_FAILED)
            credentials.unlink()
        save_private(settings_file, json.dumps({**settings, 'signed_out': True}))
    except (OSError, ValueError, AttributeError, TypeError, KeyError):
        raise StopSetup(SIGN_OUT_FAILED) from None


def connect(config, root, profile, sign_in, labels, action=None, input_file=None):
    settings_file = config / 'kairo-soulseek.json'
    key_file = config / 'kairo-soulseek-key.txt'
    settings = json.loads(settings_file.read_text('utf-8')) if settings_file.exists() else {}
    if settings and settings.get('managed') != 'linux':
        raise StopSetup(START_FAILED)
    port = settings.get('port')
    key = key_file.read_text('utf-8').strip().removeprefix('X-API-Key: ') if key_file.exists() else None
    directory = root / profile
    if action == 'SignOut':
        if not settings or not port or not key:
            raise StopSetup(SIGN_OUT_FAILED)
        sign_out(root, directory, profile, settings, settings_file, port, key)
        return
    if action == 'DownloadFolder':
        configure_download_folder(port, key, directory / 'slskd.yml', input_file.read_text('utf-8'))
        return
    if action in ('SharedFolder', 'GetSharedFolder'):
        yaml_file = directory / 'slskd.yml'
        try:
            if action == 'SharedFolder':
                selected = configure_shared_folder(port, key, yaml_file, input_file.read_text('utf-8'), config)
            else:
                _, selected = shared_folder_yaml(yaml_file.read_bytes().decode('utf-8'), '')
        except (OSError, ValueError, KeyError, TypeError):
            raise StopSetup(13) from None
        print(json.dumps({'shared': selected or ''}))
        return
    if action == 'RetryDownload':
        payload = json.loads(input_file.read_bytes())
        root = Path(local_api(port, key, 'options')['directories']['downloads'])
        if root != Path(payload['download_dir']):
            raise StopSetup(17)
        body = json.dumps(payload['request']).encode('utf-8')
        reply = local_api(port, key, 'transfers/downloads/batches', body)
        print(json.dumps(reply))
        return
    if action == 'QueueDownload':
        root = Path(local_api(port, key, 'options')['directories']['downloads'])
        payload = json.loads(input_file.read_bytes())
        folder = reserve_download_folder(root, payload['options']['destination'])
        payload['options']['destination'] = folder.name
        reply = local_api(port, key, 'transfers/downloads/batches', json.dumps(payload).encode('utf-8'))
        if len(reply.get('failures') or []) >= len(payload['files']):
            with contextlib.suppress(OSError):
                folder.rmdir()
        print(json.dumps({'download_dir': str(root), 'destination': folder.name, 'response': reply}))
        return
    if settings.get('signed_out') and not sign_in:
        raise StopSetup(SIGN_IN_REQUIRED)
    credentials_file = directory / 'login.json'
    try:
        saved = json.loads(credentials_file.read_text('utf-8')) if credentials_file.exists() else {}
    except (OSError, ValueError):
        saved = {}
    if not isinstance(saved, dict):
        saved = {}
    # Do not send the key to another app now using the old port, or start a
    # second instance on a profile whose daemon is temporarily unresponsive.
    state = None
    if port and owned_backend(root, directory, port) is not None:
        state = server_state(port, key)
        if not state:
            raise StopSetup(API_UNAVAILABLE)
    if state and state.get('isLoggedIn'):
        print(json.dumps({'username': state.get('username') or saved.get('username')}))
        return
    if sign_in:
        if state:
            # Give the running client its chance to reconnect without interrupting transfers.
            raise StopSetup(LOGIN_FAILED)
        username, password = read_in_player_sign_in(input_file, root) if input_file else read_sign_in(labels)
    else:
        username = saved.get('username')
        password = saved.get('password') or (keyring('lookup', profile) if username else None)
        if not username or not password:
            raise StopSetup(SIGN_IN_REQUIRED)
    process, ready = None, False
    errors = tempfile.TemporaryFile(dir=root)
    try:
        if not state:
            binary = install_backend(root, input_file)
            directory.mkdir(mode=0o700, exist_ok=True)
            if not port or not available_port(port):
                port = free_port()
            key = key or secrets.token_hex(32)
            process = start_backend(binary, directory, port, key, username, password, errors)
        state = wait_for_login(process, port, key, errors)
        if sign_in:
            credentials = {'username': username}
            if not keyring('store', profile, password):
                if offer_private_storage(labels):
                    credentials['password'] = password
                else:
                    credentials = None
            if credentials:
                save_private(credentials_file, json.dumps(credentials))
        if not settings:
            save_private(key_file, f'X-API-Key: {key}\n')
            settings = {'managed': 'linux', 'port': port, 'download_dir': str(directory / 'downloads')}
            save_private(settings_file, json.dumps(settings))
        elif settings.pop('signed_out', None) or settings.get('port') != port:
            if settings.get('port') != port:
                settings.setdefault('transfer_port', settings.get('port'))
                settings['port'] = port
            save_private(settings_file, json.dumps(settings))
        ready = True
        print(json.dumps({'username': (state or {}).get('username') or username}))
    finally:
        errors.close()
        if not ready and process is not None and process.poll() is None:
            process.terminate()
            with contextlib.suppress(subprocess.TimeoutExpired):
                process.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--config-dir', type=Path, required=True)
    parser.add_argument('--action', choices=('Start', 'SignIn', 'SignOut', 'DownloadFolder', 'QueueDownload', 'SharedFolder', 'GetSharedFolder', 'RetryDownload'), default='Start')
    parser.add_argument('--input-file', type=Path)
    parser.add_argument('--language', choices=PROMPTS, default='en')
    args = parser.parse_args()
    config = args.config_dir.resolve()
    root = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share') / 'kairo/soulseek'
    profile = hashlib.sha256(os.fsencode(config)).hexdigest()
    os.umask(0o077)
    try:
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        profile_lock = (contextlib.nullcontext() if args.action == 'GetSharedFolder'
                        else lock(root / f'{profile}.lock', nonblocking=True))
        with profile_lock:
            connect(config, root, profile, args.action == 'SignIn', PROMPTS[args.language], args.action, args.input_file)
    except StopSetup as error:
        return error.code
    except (OSError, ValueError, TypeError, KeyError, AttributeError, subprocess.SubprocessError):
        return START_FAILED
    return 0


def cancel_setup(*_):
    raise StopSetup(CANCELLED)


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, cancel_setup)
    raise SystemExit(main())

"""Exercise KAIRO's slskd workflow through real mpv and curl."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import hashlib
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
from threading import Thread
import unittest


ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which('mpv.exe' if os.name == 'nt' else 'mpv')
CURL = shutil.which('curl.exe' if os.name == 'nt' else 'curl')
KEY = 'disposable-soulseek-fixture-key'
SEARCH_ID = 'a1111111-1111-4111-a111-111111111111'
BATCH_ID = 'b2222222-2222-4222-b222-222222222222'
NEXT_BATCH_ID = 'c3333333-3333-4333-c333-333333333333'
FOLDER = r'@@peer\Music\Fixture Album'
SIGN_IN_PASSWORD = 'disposable-vérification-ログ'

SIGN_IN_DRIVER = """
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function hit_id(id)
    for _,hit in ipairs(c.hits) do if hit.id==id then return hit end end
end
local function draw(w,h)
    assert(c.layout(w,h))
    c.hits={};X.draw_soulseek()
end
local function key(id)
    mp.commandv('script-binding',mp.get_script_name()..'/settings-search-'..id)
    coroutine.yield()
end
local work=coroutine.create(function()
    c.set_mode('soulseek')
    draw(960,540)
    hit_id('soulseek-action-sign-in').fn()
    assert(c.mode=='soulseek-sign-in' and X.inline_setting.row.id=='username')
    key('enter')
    assert(X.inline_setting.secure)
    key('enter')
    assert(X.inline_setting.row.id=='username' and X.soulseek.sign_in.error)
    key('tab')
    assert(X.inline_setting.secure)
    key('tab-back')
    assert(X.inline_setting.row.id=='username')
    X.mouse_back()
    assert(c.mode=='soulseek' and not X.soulseek.sign_in and not X.inline_setting)
    draw(960,540)
    hit_id('soulseek-action-sign-in').fn()
    X.inline_setting.text='fixture-user'
    X.inline_setting.on_change('fixture-user')
    key('enter')
    local canary=os.getenv('KAIRO_SIGN_IN_CANARY')
    X.inline_setting.text=canary
    X.inline_setting.on_change(canary)
    X.settings_search_cursor=#canary
    for _,size in ipairs({{432,768},{640,360},{960,540}}) do
        for _,language in ipairs({'JP / EN','EN / JP','English only','Japanese only','Português'}) do
            c.prefs.language=language
            draw(size[1],size[2])
            local field=assert(hit_id('soulseek-sign-in-password'))
            assert(field.y+field.h<hit_id('soft1').y and hit_id('soft2'))
            assert(X.inline_setting.geometry.q==X.masked_text(canary))
            assert(not X.inline_setting.geometry.q:find(canary,1,true))
            field.fn(field.x+8)
            assert(X.settings_search_cursor==0)
        end
    end
    key('enter')
    assert(c.mode=='soulseek' and not X.soulseek.sign_in and not X.inline_setting)
    local progress
    while X.soulseek.connecting do
        if X.soulseek.setup_bytes and not progress then
            progress=X.soulseek.setup_bytes
            local label,shown=X.label,false
            X.label=function(x,y,text,...)
                if text:find('2 KB',1,true) then shown=true end
                return label(x,y,text,...)
            end
            draw(432,768)
            X.label=label
            assert(shown,'setup progress missing from the connection page')
        end
        coroutine.yield()
    end
    assert(progress==2048 and not X.soulseek.setup_bytes,'missing or stale setup progress')
    assert(X.soulseek.configured and X.soulseek.config.username=='fixture-user',X.soulseek.connection_status)
    X.soulseek_connect()
    while X.soulseek.connecting do coroutine.yield() end
    assert(X.soulseek.configured and X.soulseek.config.username=='fixture-user',X.soulseek.connection_status)
    c.set_mode('activity-log')
    local log=c.get_list()
    assert(log[1].event=='Connected to Soulseek')
    assert(not c.utils.format_json(log):find(canary,1,true))
    mp.commandv('quit','0')
end)
mp.add_periodic_timer(.06,function()
    if coroutine.status(work)=='dead' then return end
    local ok,err=coroutine.resume(work)
    if not ok then mp.msg.error(err);mp.commandv('quit','1') end
end)
mp.add_timeout(30,function() mp.commandv('quit','2') end)
"""

WINDOWS_FIXTURE_BACKEND = """
# Exercise the real PowerShell credential handoff and persistence against a
# disposable backend. All of the profile, login and restart logic stays intact.
function Install-Backend {
    if (!$InputFile) { return }
    $stage = Join-Path $root 'fixture'
    [IO.Directory]::CreateDirectory($stage) | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $stage 'slskd.zip'),[byte[]]::new(2048))
    Save-PrivateFile $InputFile 'download:fixture'
    Start-Sleep -Milliseconds 1600
}
function Start-Backend($login) {
    if ($login.UserName -ne 'fixture-user' -or
        $login.GetNetworkCredential().Password -cne $env:KAIRO_SIGN_IN_CANARY) { throw 'Fixture login mismatch' }
    $script:fixtureLoggedIn = $true
}
function Get-ServerState {
    if ($fixtureLoggedIn) { @{isLoggedIn=$true;username='fixture-user'} }
}
"""

LINUX_FIXTURE_BACKEND = """
import importlib.util
import os
from pathlib import Path
import sys

spec = importlib.util.spec_from_file_location('soulseek', Path(os.environ['KAIRO_ROOT']) /
    'kairo-modules/system/assets/soulseek-linux.py')
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)

def install(root, marker):
    if marker:
        stage = root / 'fixture'
        stage.mkdir()
        (stage / 'slskd.zip').write_bytes(bytes(2048))
        helper.save_private(marker, 'download:fixture')
        helper.time.sleep(1.6)

helper.install_backend = install
helper.server_state = lambda *_: None
helper.wait_for_login = lambda *_: {'username': 'fixture-user'}

def keyring(action, profile, password=None):
    if action == 'store':
        return password == os.environ['KAIRO_SIGN_IN_CANARY']
    return os.environ['KAIRO_SIGN_IN_CANARY']

def start(binary, directory, port, key, username, password, errors):
    if username != 'fixture-user' or password != os.environ['KAIRO_SIGN_IN_CANARY']:
        raise ValueError('Fixture login mismatch')

helper.keyring = keyring
helper.start_backend = start
sys.exit(helper.main())
"""

DRIVER = """
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local work=coroutine.create(function()
    local partial=os.getenv('KAIRO_PARTIAL')=='1'
    local managed=os.getenv('KAIRO_MANAGED')=='1'
    local reopen=os.getenv('KAIRO_REOPEN')=='1'
    local file_count=partial and 1 or 2
    local function wait_for(test,label)
        local until_time=mp.get_time()+8
        while not test() and mp.get_time()<until_time do coroutine.yield() end
        assert(test(),(label or 'condition timed out')..': '..tostring(X.soulseek.search_status))
    end
    if reopen then X.soulseek_open()
    else
        c.set_mode('online-media')
        X.online.history={'https://example.invalid/fixture'}
        assert(c.layout(432,768))
        c.hits={};X.draw_online_deck()
        assert(X.collection_tab(1) and X.collection_focus=='online-url-input','first Tab should reach the URL')
        c.activate()
        assert(X.inline_setting,'URL must be editable from the keyboard')
        X.settings_search_finish()
        assert(X.collection_tab(1) and X.collection_focus=='online-play-btn','leaving the URL should move to Play')
        for _=1,#c.hits do
            if X.collection_focus=='online-item-remove-1' then break end
            X.collection_tab(1)
        end
        assert(X.collection_focus=='online-item-remove-1','Tab never reached Remove')
        c.activate()
        assert(#X.online.history==0,'keyboard removal failed')
        c.back()
        X.open_library()
        X.nav_to(X.nav_index('movies'))
        X.query='東京';X.invalidate()
        assert(not X.library_find_soulseek(),'video search offered a Soulseek handoff')
        X.nav_to(X.nav_index('music'))
        assert(not X.library_find_soulseek(),'blank search offered a Soulseek handoff')
        X.library.files={c.path('~~/Existing Artist.flac')};X.bump_index()
        X.query='Existing Artist';X.invalidate()
        assert(not X.library_find_soulseek(),'matching local music offered a Soulseek handoff')
        X.library.files={};X.bump_index()
        X.query='  東京 ';X.invalidate()
        X.scan_busy=true
        assert(not X.library_find_soulseek(),'unfinished index offered a Soulseek handoff')
        X.scan_busy=false
        assert(not X.soulseek.searching,'typing in Library contacted Soulseek')
        local key=c.path('~~/kairo-soulseek-key.txt')
        assert(os.rename(key,key..'.saved'))
        assert(X.library_find_soulseek() and c.mode=='soulseek')
        assert(X.soulseek.library_query=='東京' and not X.soulseek.searching)
        c.back()
        assert(c.mode=='library' and X.query=='  東京 ')
        assert(os.rename(key..'.saved',key))
        assert(c.layout(managed and 432 or 960,managed and 768 or 600))
        c.hits={};X.draw_browser()
        local find
        for _,target in ipairs(c.hits) do if target.id=='library-find-soulseek' then find=target end end
        assert(find and find.w>0 and find.h>0,'no Find on Soulseek control')
        assert(find.x>=0 and find.y>=0 and find.x+find.w<=c.W and find.y+find.h<=c.H)
        if managed then c.activate() else find.fn() end
        assert(c.mode=='soulseek')
    end
    if managed then
        assert(X.soulseek.connecting and not X.soulseek.configured)
        wait_for(function() return not X.soulseek.connecting end)
    end
    assert(X.soulseek.configured,X.soulseek.connection_status)
    if managed then assert(X.soulseek.config.username=='Fixture Account') end
    if reopen then
        local jobs=X.soulseek_downloads()
        if managed then
            assert(#jobs==2 and jobs[2].imported)
            assert(jobs[1].root==os.getenv('KAIRO_NEW_DOWNLOADS'))
        else
            assert(#jobs==2 and jobs[1].imported and jobs[1].layout==2)
            assert(jobs[2].relative=='KAIRO/123456789-432100-1/Legacy Album')
        end
        assert(#X.library.files==file_count and #X.library.roots==1)
        return
    end
    wait_for(function() return not X.soulseek.searching end)
    assert(X.soulseek.query=='東京','Library query did not reach Soulseek')
    c.hits={};X.draw_soulseek()
    X.collection_focus='soulseek-action-format'
    c.activate()
    assert(X.dropdown and X.dropdown.sel==1,'Enter did not open the format picker')
    c.move('down')
    assert(X.dropdown.sel==2 and X.collection_focus=='soulseek-action-format','picker lost keyboard focus')
    c.activate()
    assert(X.soulseek.format=='Lossless','keyboard format selection was not applied')
    local group=assert(X.soulseek.results[1])
    assert(#X.soulseek.results==1 and #group.files==1 and group.title=='Fixture Album')
    assert(#X.soulseek.visible_results==1 and not X.soulseek.visible_results[1].free_slot)
    X.soulseek_filter('MP3',false);assert(#X.soulseek.visible_results==0)
    X.soulseek_filter('Lossless',false);assert(#X.soulseek.visible_results==1)
    X.soulseek_filter('FLAC',true);assert(#X.soulseek.visible_results==0)
    X.soulseek_filter('All formats',false)
    X.soulseek_open_folder(group)
    wait_for(function() return X.soulseek.folder.complete end)
    assert(#X.soulseek.folder.files==2)
    X.soulseek_download(X.soulseek.folder,X.soulseek.folder.files)
    wait_for(function() return c.mode=='soulseek-downloads' and #X.soulseek_downloads()==1 end,'batch queued')
    local job=X.soulseek_downloads()[1]
    local id=job.id
    assert(job.layout==2 and job.relative==(partial and 'Fixture Album (2)' or 'Fixture Album'))
    assert(job.folder==job.root..'/'..job.relative)
    wait_for(function() return (X.soulseek.download_status[id] or {}).finished==(partial and 0 or 1) end,'first batch state')
    assert(X.soulseek.download_status[id].failed==(partial and 1 or 0),'rejected transfer counted twice')
    X.soulseek_open_transfer(job)
    assert(c.mode=='soulseek-transfer')
    local state=X.soulseek.download_status[id]
    assert(#state.files==2)
    assert(state.files[2].phase==(partial and 'rejected' or 'remote'))
    X.soulseek_import(job)
    assert(#X.library.files==0 and not job.imported,'a transfer marked complete had not moved to disk')
    if not partial then
        wait_for(function() return (X.soulseek.download_status[id] or {}).ready==1 end,'first track is ready')
        X.soulseek_import(job)
        assert(#X.library.files==1 and not job.imported,'ready track not added during active batch')
        assert(X.library.files[1]:match('01.flac$'))
        X.soulseek_import(job)
        assert(#X.library.files==1,'same track imported twice')
    end
    c.back()
    assert(c.mode=='soulseek-downloads')
    wait_for(function() return (X.soulseek.download_status[id] or {}).finished==file_count end,'final batch closed')
    X.soulseek_import(job)
    assert(job.imported and #X.library.files==file_count and #X.library.roots==1,\n        tostring(job.imported)..' library='..#X.library.files..' roots='..#X.library.roots..' scan='..tostring(X.scan_busy)\n        ..' '..c.utils.format_json(X.soulseek.download_status[id]))
    assert(mp.get_property_number('playlist-count')==0 and mp.get_property_bool('idle-active'))
    assert(#c.read(c.path('~~/kairo-library.json')).files==file_count)
    if managed then
        local old=X.soulseek.config.dir
        X.folder_dialog=function(_,callback,initial)
            assert(initial==old)
            callback(os.getenv('KAIRO_NEW_DOWNLOADS'))
        end
        X.soulseek_change_download_folder()
        wait_for(function() return not X.soulseek.changing_folder end)
        assert(X.soulseek.config.dir==old,'active transfers were rerouted')
        X.soulseek_change_download_folder()
        wait_for(function() return not X.soulseek.changing_folder end)
        assert(X.soulseek.config.dir==os.getenv('KAIRO_NEW_DOWNLOADS'),'folder change did not take effect')
        assert(X.soulseek_downloads()[1]==job and job.folder:sub(1,#old)==old)
        X.soulseek_download(X.soulseek.folder,X.soulseek.folder.files)
        wait_for(function() return #X.soulseek_downloads()==2 end)
        local latest=X.soulseek_downloads()[1]
        assert(latest.root==os.getenv('KAIRO_NEW_DOWNLOADS') and latest.relative=='Fixture Album (2)')
        c.back()
        assert(c.mode=='soulseek')
        c.set_mode('soulseek-connection')
        for _,layout in ipairs({{432,768},{540,350},{1000,600}}) do
            for _,language in ipairs({'English only','Japanese only','JP / EN','EN / JP','Português'}) do
                c.prefs.language=language
                assert(c.layout(layout[1],layout[2]))
                c.hits={};X.draw_soulseek()
                local sign_out
                for _,target in ipairs(c.hits) do
                    if target.id=='soulseek-action-sign-out' then sign_out=target;break end
                end
                assert(sign_out and sign_out.x>=0 and sign_out.y>=0
                    and sign_out.x+sign_out.w<=c.W and sign_out.y+sign_out.h<=c.H)
                c.input_mode='keyboard'
                X.collection_focus=sign_out.id
                c.activate()
                assert(c.mode=='soulseek-sign-out' and X.collection_focus=='soft1')
                c.back()
                assert(c.mode=='soulseek-connection' and X.soulseek.configured)
            end
        end
        local own=os.getenv('KAIRO_SHARE')
        X.folder_dialog=function(_,callback) callback(own) end
        X.soulseek_choose_share(false)
        assert(c.mode=='soulseek-share' and X.soulseek.config.share~=own)
        c.back()
        assert(c.mode=='soulseek-connection' and X.soulseek.config.share~=own)
        X.soulseek_choose_share(false)
        X.soulseek_apply_share()
        wait_for(function() return not X.soulseek.changing_share end)
        assert(X.soulseek.config.share==own,'configured share did not update: '..tostring(X.soulseek.config.share))
        X.soulseek_choose_share(true)
        assert(c.mode=='soulseek-share')
        X.soulseek_apply_share()
        wait_for(function() return not X.soulseek.changing_share end)
        assert(X.soulseek.config.share==false,'managed share was not removed')
    end
    c.back()
    assert(c.mode=='soulseek')
    c.back()
    assert(c.mode=='library' and X.browser.view=='music' and X.query=='  東京 ',
        'Back did not restore the original Library search')
    if not managed then
        local file=c.path('~~/kairo-soulseek-downloads.json')
        local persisted=c.read(file)
        local relative='KAIRO/123456789-432100-1/Legacy Album'
        persisted[#persisted+1]={id='d4444444-4444-4444-a444-444444444444',port=job.port,root=job.root,
            relative=relative,folder=job.root..'/'..relative,title='Legacy Album',requested=1}
        assert(c.write(file,persisted))
        c.set_mode('soulseek')
        X.open_library()
        assert(X.library_find_soulseek())
        c.back()
        assert(c.mode=='library' and X.query=='  東京 ',
            'Back skipped Library when Library was originally opened from Soulseek')
    end
end)
local timer
timer=mp.add_periodic_timer(.03,function()
    local ok,err=coroutine.resume(work)
    if not ok or coroutine.status(work)=='dead' then
        timer:kill()
        if not ok then mp.msg.error(err) end
        mp.commandv('quit',ok and '0' or '1')
    end
end)
"""


class Fixture(BaseHTTPRequestHandler):
    def respond(self, payload, status=200):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass

    def read_payload(self):
        return json.loads(self.rfile.read(int(self.headers['Content-Length'])))

    def download_location(self):
        state = self.server.state
        yaml = state.get('slskd_yaml')
        line = next((line for line in yaml.read_text(encoding='utf-8').splitlines()
                     if line.startswith('  downloads: ')), '') if yaml else ''
        return Path(json.loads(line.partition(': ')[2])) if line else state['downloads']

    def shared_locations(self):
        yaml = self.server.state.get('slskd_yaml')
        if not yaml:
            return []
        lines = yaml.read_text(encoding='utf-8').splitlines()
        return [json.loads(line.strip()[2:].split(' # KAIRO shared folder')[0])
                for line in lines if line.startswith('    - ')]

    def do_PUT(self):
        if self.headers.get('X-API-Key') == KEY and self.path == '/api/v0/shares':
            self.server.state['scans'].append(self.shared_locations())
            self.send_response(204)
            self.end_headers()
        else:
            self.respond({}, 400)

    def do_POST(self):
        if self.headers.get('X-API-Key') != KEY:
            self.respond({}, 401)
            return
        state = self.server.state
        payload = self.read_payload()
        if self.path == '/api/v0/searches' and payload == {
            'searchText': state.get('query', '東京'), 'fileLimit': 1000, 'responseLimit': 100,
        }:
            self.respond({'id': SEARCH_ID})
        elif self.path == '/api/v0/users/Fixture%20Peer/directory' and payload == {'directory': FOLDER}:
            self.respond([{'name': FOLDER, 'files': [
                {'filename': '01.flac', 'size': 18}, {'filename': '02.flac', 'size': 19},
                {'filename': 'unrelated.exe', 'size': 99},
            ]}])
        elif self.path == '/api/v0/transfers/downloads/batches' and payload['username'] == 'Fixture Peer':
            expected = [{'filename': FOLDER + r'\01.flac', 'size': 18},
                        {'filename': FOLDER + r'\02.flac', 'size': 19}]
            if payload['files'] != expected:
                self.respond({}, 400)
                return
            batch = NEXT_BATCH_ID if 'folder' in state else BATCH_ID
            state['folder'] = self.download_location() / payload['options']['destination']
            state['folder'].mkdir(parents=True, exist_ok=True)
            failures = [{'filename': expected[1]['filename'], 'message': 'fixture rejection'}] if state.get('partial') else []
            self.respond({'batch': {'id': batch}, 'failures': failures}, 207 if failures else 201)
        else:
            self.respond({}, 400)

    def do_GET(self):
        if self.headers.get('X-API-Key') != KEY:
            self.respond({}, 401)
            return
        state = self.server.state
        if self.path == '/api/v0/server':
            state['connections'] += 1
            self.respond({'isConnected': True, 'isLoggedIn': True, 'username': 'Fixture Account'})
        elif self.path == '/api/v0/options':
            self.respond({'directories': {'downloads': self.download_location().as_posix()},
                          'shares': {'directories': self.shared_locations()}})
        elif self.path == '/api/v0/transfers/downloads':
            active = state['moving'] == 0
            state['moving'] += 1
            self.respond([{'directories': [{'files': [{'state': 'InProgress'}]}]}] if active else [])
        elif self.path == '/api/v0/searches/' + SEARCH_ID + '?includeResponses=true':
            self.respond({'fileCount': 2, 'isComplete': True, 'responses': [{
                'username': 'Fixture Peer', 'hasFreeUploadSlot': False, 'queueLength': 8, 'files': [
                    {'filename': FOLDER + r'\01.flac', 'size': 18},
                    {'filename': FOLDER + r'\unrelated.exe', 'size': 99},
                ]
            }]})
        elif self.path == '/api/v0/transfers/downloads/batches/' + BATCH_ID:
            state['polls'] += 1
            partial = state.get('partial')
            count = min(1, state['polls'] - 1) if partial else (2 if state['polls']>=3 else 1)
            (state['folder'] / 'unrelated.flac').write_bytes(b'not part of the batch')
            for index, length in enumerate((18, 19), 1):
                if index <= count and state['polls']>=2:
                    (state['folder'] / f'{index:02d}.flac').write_bytes(b'\0' * length)
            self.respond({'id': BATCH_ID, 'transfers': [
                {'filename': FOLDER + f'\\{index:02d}.flac',
                 'state': ('Completed, Rejected' if partial and index == 2 else
                           'Completed, Succeeded' if index <= count else
                           'Queued, Remotely' if index==2 else 'InProgress'),
                 'size': length, 'bytesTransferred': length if index <= count else 0}
                for index, length in enumerate((18, 19), 1)
            ]})
        else:
            self.respond({}, 404)


def use_fixture_backend(cfg):
    """Treat the local Python HTTP fixture as this profile's running slskd."""
    assets = cfg / 'kairo-modules/system/assets'
    if os.name == 'nt':
        script = assets / 'soulseek-windows.ps1'
        marker, stub = '$profileLock =', 'function Get-ManagedBackend { return $true }'
    else:
        script = assets / 'soulseek-linux.py'
        marker, stub = 'def sign_out(', 'def owned_backend(*args): return 1\n'
    source = script.read_text('utf-8')
    script.write_text(source.replace(marker, stub + '\n' + marker, 1), encoding='utf-8')


@unittest.skipUnless(MPV and CURL, 'mpv and curl are required')
class Soulseek(unittest.TestCase):
    def test_in_player_sign_in_and_saved_reconnect(self):
        self.exercise_login()

    def test_recover_occupied_port_without_contacting_its_listener(self):
        with socket.socket() as occupied:
            occupied.bind(('127.0.0.1', 0))
            occupied.listen()
            self.exercise_login(occupied.getsockname()[1])
            occupied.setblocking(False)
            with self.assertRaises(BlockingIOError):
                occupied.accept()

    def exercise_login(self, occupied_port=None):
        with tempfile.TemporaryDirectory(prefix='kairo-soulseek-login-') as tmp:
            cfg = Path(tmp).resolve()
            assets = cfg / 'kairo-modules/system/assets'
            shutil.copytree(ROOT / 'kairo-modules/system', assets.parent)
            if os.name == 'nt':
                name = 'soulseek-windows.ps1'
                source = (ROOT / 'kairo-modules/system/assets' / name).read_text('utf-8')
                source = source.replace('$locked = $false', WINDOWS_FIXTURE_BACKEND + '\n$locked = $false', 1)
            else:
                name = 'soulseek-linux.py'
                source = LINUX_FIXTURE_BACKEND
            (assets / name).write_text(source, encoding='utf-8')
            if occupied_port:
                (cfg / 'kairo-soulseek.json').write_text(json.dumps({
                    'port': occupied_port, 'signed_out': True, 'download_dir': cfg.as_posix(),
                    'managed': 'windows' if os.name == 'nt' else 'linux',
                }))
                (cfg / 'kairo-soulseek-key.txt').write_text('X-API-Key: ' + KEY + '\n')
            (cfg / 'kairo-preferences.json').write_text('{"ui":{"auto_update_check":"no"}}')
            script = cfg / 'driver.lua'
            script.write_text(SIGN_IN_DRIVER, encoding='utf-8')
            log = cfg / 'player.log'
            runtime = cfg / 'runtime'
            result = subprocess.run([MPV, '--config-dir=' + str(cfg), '--load-scripts=no',
                                     '--script=' + str(script), '--idle=yes', '--vo=null', '--ao=null',
                                     '--force-window=no', '--log-file=' + str(log)],
                                    env=dict(os.environ, KAIRO_ROOT=ROOT.as_posix(),
                                             KAIRO_SIGN_IN_CANARY=SIGN_IN_PASSWORD,
                                             LOCALAPPDATA=str(runtime), XDG_DATA_HOME=str(runtime)),
                                    capture_output=True, timeout=35)
            details = log.read_text(encoding='utf-8', errors='replace')
            self.assertNotIn(SIGN_IN_PASSWORD, details)
            errors = '\n'.join(line for line in details.splitlines() if any(
                marker in line for marker in ('[e][driver]', '[f][driver]', 'status:', 'soulseek-windows.ps1"')))
            self.assertEqual(result.returncode, 0, errors or details[-3000:])
            self.assertFalse(list(cfg.glob('kairo-soulseek-*.tmp*')))
            self.assertFalse(list(runtime.rglob('credentials')))
            settings = json.loads((cfg / 'kairo-soulseek.json').read_bytes())
            self.assertEqual(settings['managed'], 'windows' if os.name == 'nt' else 'linux')
            if occupied_port:
                self.assertNotEqual(settings['port'], occupied_port)
                self.assertEqual(settings['transfer_port'], occupied_port)
                self.assertEqual(settings['download_dir'], cfg.as_posix())
                self.assertNotIn('signed_out', settings)
            if os.name == 'nt':
                saved, = runtime.rglob('kairo-soulseek-login.clixml')
                self.assertNotIn(SIGN_IN_PASSWORD, saved.read_text('utf-8'))
            else:
                saved, = runtime.rglob('login.json')
                self.assertEqual(json.loads(saved.read_bytes()), {'username': 'fixture-user'})

    def test_search_folder_queue_completion_import_and_reopen(self):
        self.exercise_import(partial=False)

    def test_partial_batch_preserves_successful_file(self):
        self.exercise_import(partial=True)

    def test_managed_connection_is_ready_before_search_and_reopens(self):
        self.exercise_import(partial=False, managed=True)

    def exercise_import(self, partial, managed=False):
        with tempfile.TemporaryDirectory(prefix='kairo-soulseek-') as tmp:
            cfg = Path(tmp).resolve()  # Windows runners may expose TEMP as a short DOS path.
            shutil.copytree(ROOT / 'kairo-modules/system', cfg / 'kairo-modules/system')
            server = ThreadingHTTPServer(('127.0.0.1', 0), Fixture)
            server.state = {'downloads': cfg / 'downloads', 'polls': 0, 'partial': partial,
                            'connections': 0, 'moving': 0, 'scans': []}
            server.state['downloads'].mkdir()
            new_folder = cfg / 'selected 日本語 downloads'
            new_folder.mkdir()
            existing = (server.state['downloads'] if partial else new_folder) / 'Fixture Album'
            existing.mkdir()
            (existing / 'untouched.flac').write_bytes(b'existing album')
            shared_folder = cfg / '共有 Música'
            shared_folder.mkdir()
            external_folder = cfg / 'Existing shares'
            external_folder.mkdir()
            runtime = cfg / 'disposable-runtime'
            if managed:
                use_fixture_backend(cfg)
                profile = hashlib.sha256((str(cfg.resolve()).upper() if os.name == 'nt' else str(cfg.resolve())).encode()).hexdigest()
                if os.name == 'nt':
                    area = runtime / 'KAIRO' / 'Soulseek' / profile.upper()
                else:
                    area = runtime / 'kairo' / 'soulseek' / profile
                area.mkdir(parents=True)
                server.state['slskd_yaml'] = area / 'slskd.yml'
                server.state['slskd_yaml'].write_text(
                    'directories:\n  incomplete: ~\nshares:\n  directories:\n    - '
                    + json.dumps(str(external_folder)) + '\nweb:\n  https: ~\n')
            (cfg / 'kairo-soulseek.json').write_text(json.dumps({
                'port': server.server_port, 'download_dir': server.state['downloads'].as_posix(),
                'managed': ('windows' if os.name == 'nt' else 'linux') if managed else None,
            }))
            (cfg / 'kairo-soulseek-key.txt').write_text('X-API-Key: ' + KEY + '\n')
            (cfg / 'kairo-preferences.json').write_text(json.dumps({
                'ui': {'auto_update_check': 'no', 'library_read_tags': 'no'}, 'options': {}
            }))
            (cfg / 'driver.lua').write_text(DRIVER, encoding='utf-8')
            thread = Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                for reopen in ('0', '1'):
                    log = cfg / ('player-' + reopen + '.log')
                    result = subprocess.run(
                        [MPV, '--config-dir=' + str(cfg), '--load-scripts=no',
                         '--script=' + str(cfg / 'driver.lua'), '--idle=yes', '--vo=null', '--ao=null',
                         '--force-window=no', '--log-file=' + str(log)],
                        env=dict(os.environ, KAIRO_ROOT=ROOT.as_posix(), KAIRO_REOPEN=reopen,
                                 KAIRO_MANAGED='1' if managed else '0',
                                 KAIRO_NEW_DOWNLOADS=new_folder.resolve().as_posix(),
                                 KAIRO_SHARE=shared_folder.resolve().as_posix(),
                                 LOCALAPPDATA=str(runtime), XDG_DATA_HOME=str(runtime),
                                 KAIRO_PARTIAL='1' if partial else '0'),
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)
                    details = log.read_text(encoding='utf-8', errors='replace')
                    self.assertNotIn(KEY, details, 'API key appeared in mpv diagnostics')
                    self.assertEqual(result.returncode, 0, '\n'.join(line for line in details.splitlines() if '[e][driver]' in line or 'soulseek-windows.ps1' in line or 'status:' in line) or details[-4500:])
                self.assertEqual(server.state['connections'], 2 if managed else 0)
                self.assertEqual((existing / 'untouched.flac').read_bytes(), b'existing album')
                if managed:
                    self.assertEqual(server.state['scans'],
                                     [[str(shared_folder), str(external_folder)], [str(external_folder)]])
            finally:
                server.shutdown()
                server.server_close()
                thread.join(timeout=3)


if __name__ == '__main__':
    unittest.main()

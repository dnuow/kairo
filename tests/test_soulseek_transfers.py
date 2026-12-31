"""Control the transfers from real mpv against a disposable slskd API."""
from collections import Counter
from http.server import ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from threading import Thread
import unittest

from test_soulseek import BATCH_ID, CURL, Fixture, KEY, MPV, ROOT, use_fixture_backend


PEER = 'Disposable Peer'
NAMES = [r'Music\Album\01.flac', r'Music\Album\02.flac', r'Music\Album\03.flac']
IDS = [f'10000000-0000-4000-a000-{i:012d}' for i in range(1, 4)]

DRIVER = """
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X,S=c.X,c.X.soulseek
local co=coroutine.create(function()
    local function wait_for(fn,message)
        local deadline=mp.get_time()+11
        while not fn() and mp.get_time()<deadline do coroutine.yield() end
        assert(fn(),message)
    end
    X.soulseek_open()
    if os.getenv('KAIRO_MANAGED')=='1' then
        wait_for(function() return S.configured end,'managed connection not ready')
    end
    local job=assert(X.soulseek_downloads()[1])
    X.soulseek_open_downloads()
    X.soulseek_open_transfer(job)
    local function state() return S.download_status[job.id] or {files={}} end
    local function track(i)
        return state().files[i] or {}
    end
    local function phase(i) return track(i).phase end
    local function active(i)
        return not S.transfer_busy and (phase(i)=='active' or phase(i)=='remote')
    end
    local function click(id)
        c.hits={}
        X.draw_soulseek()
        for _,hit in ipairs(c.hits) do if hit.id==id then hit.fn();return end end
        error('missing hit '..id)
    end
    assert(c.layout(480,760))
    if os.getenv('KAIRO_REOPEN')=='0' then
        wait_for(function() return phase(2)=='active' end,'missing original pending track')
        assert(phase(1)=='complete' and phase(3)=='failed')
        click('soulseek-row-action2')
        assert(X.dropdown and #X.dropdown.items==2)
        click('dd1')
        wait_for(function() return not S.transfer_busy and phase(2)=='paused' end,'pause did not settle')
        assert(phase(1)=='complete' and phase(3)=='failed','pausing affected another track')
        X.soulseek_import(job)
        assert(#X.library.files==1 and not job.imported,'completed track could not be added during pause')
        return
    end
    wait_for(function() return phase(2)=='paused' end,'paused state did not survive re-open')
    assert(#X.library.files==1 and phase(1)=='complete')
    if os.getenv('KAIRO_CHANGED_ROOT')=='1' then
        click('soulseek-row-action2')
        click('dd1')
        wait_for(function() return not S.transfer_busy end,'changed destination check did not finish')
        assert(not job.retry_by_file,tostring(c.notice))
        wait_for(function() return phase(2)=='paused' end,'the original pause did not survive the failed retry')
        return
    end
    c.sel=2
    c.hits={};X.draw_soulseek()
    c.activate()
    assert(X.dropdown,'keyboard could not open track actions')
    click('dd2')
    assert(c.mode=='soulseek-cancel-download')
    click('soft1')
    assert(c.mode=='soulseek-transfer' and phase(2)=='paused')
    click('soulseek-row-action2')
    click('dd1')
    wait_for(function() return active(2) and track(2).size==20 and track(2).bytes==9 end,
        'resume did not carry the second track into its new attempt')
    assert(phase(1)=='complete' and phase(3)=='failed')
    click('soulseek-row-action2')
    click('dd2')
    click('soft2')
    wait_for(function() return not S.transfer_busy and phase(2)=='cancelled' end,'cancel did not settle')
    assert(phase(1)=='complete' and #X.library.files==1)
    click('soulseek-action-manage')
    click('dd1')
    wait_for(function() return active(2) and active(3) end,'batch Retry did not requeue both unsuccessful tracks')
    assert(phase(1)=='complete' and #X.library.files==1)
    click('soulseek-action-batch')
    wait_for(function() return not S.transfer_busy and phase(2)=='paused' and phase(3)=='paused' end,
        'batch Pause did not stop both pending tracks')
    click('soulseek-action-batch')
    wait_for(function() return active(2) and active(3) end,'batch Resume did not requeue both paused tracks')
    assert(phase(1)=='complete' and #X.library.files==1)
    assert(mp.get_property_number('playlist-count')==0)
end)
local timer
timer=mp.add_periodic_timer(.03,function()
    local ok,err=coroutine.resume(co)
    if not ok or coroutine.status(co)=='dead' then
        timer:kill()
        if not ok then mp.msg.error(err) end
        mp.commandv('quit',ok and '0' or '1')
    end
end)
"""


class TransferFixture(Fixture):
    def do_GET(self):
        prefix = '/api/v0/transfers/downloads/batches/'
        if self.path.startswith(prefix):
            assert self.headers['X-API-Key'] == KEY
            batch = self.path.removeprefix(prefix)
            files = self.server.state['batches'].get(batch)
            if files is None:
                self.respond({}, 404)
            else:
                self.respond({'id':batch, 'username':PEER, 'transfers':files})
        else:
            super().do_GET()

    def do_POST(self):
        assert self.headers['X-API-Key'] == KEY
        assert self.path == '/api/v0/transfers/downloads/batches'
        body = self.read_payload()
        assert body['username'] == PEER
        assert body['options'] == {'destination': 'Album'}
        assert NAMES[0] not in {file['filename'] for file in body['files']}
        batches = self.server.state['batches']
        new_id = body['id']
        assert new_id not in batches
        self.server.state['queued'].append([file['filename'] for file in body['files']])
        batches[new_id] = [
            dict(file, id=f'20000000-0000-4000-a000-{len(batches)*10+i:012d}',
                 state='InProgress', bytesTransferred=9)
            for i, file in enumerate(body['files'])
        ]
        self.respond({'batch':{'id':new_id}, 'failures':[]}, 201)

    def do_DELETE(self):
        assert self.headers['X-API-Key'] == KEY
        prefix = '/api/v0/transfers/downloads/Disposable%20Peer/'
        assert self.path.startswith(prefix) and self.path.endswith('?remove=false')
        transfer_id = self.path[len(prefix):].split('?')[0]
        for files in self.server.state['batches'].values():
            for file in files:
                if file['id'] == transfer_id and not file['state'].startswith('Completed'):
                    file['state'] = 'Completed, Cancelled'
                    self.server.state['stopped'].append(file['filename'])
                    self.send_response(204)
                    self.end_headers()
                    return
        self.respond({}, 404)


@unittest.skipUnless(MPV and CURL, 'mpv and curl are required')
class TransferControls(unittest.TestCase):
    def test_pause_reopen_resume_cancel_and_retry(self):
        for managed in (False, True):
            with self.subTest(managed=managed), tempfile.TemporaryDirectory(prefix='kairo-control-') as tmp:
                cfg = Path(tmp)
                shutil.copytree(ROOT / 'kairo-modules/system', cfg / 'kairo-modules/system')
                if managed:
                    use_fixture_backend(cfg)
                download = cfg / 'downloads'
                album = download / 'Album'
                album.mkdir(parents=True)
                (album / '01.flac').write_bytes(bytes(18))
                alternate = cfg / 'alternate'
                alternate.mkdir()
                server = ThreadingHTTPServer(('127.0.0.1', 0), TransferFixture)
                server.state = {'downloads':download, 'connections':0, 'queued':[], 'stopped':[], 'batches':{
                    BATCH_ID:[dict(id=id, filename=name, size=size, state=phase, bytesTransferred=received)
                              for id,name,size,phase,received in zip(IDS,NAMES,[18,20,22],
                                  ['Completed, Succeeded','InProgress','Completed, Errored'],[18,9,0])],
                }}
                (cfg/'kairo-soulseek.json').write_text(json.dumps({
                    'port':server.server_port,'download_dir':download.as_posix(),
                    'transfer_port':13579,
                    'managed': ('windows' if os.name=='nt' else 'linux') if managed else None,
                }))
                (cfg/'kairo-soulseek-key.txt').write_text('X-API-Key: '+KEY+'\n')
                (cfg/'kairo-preferences.json').write_text(json.dumps({
                    'ui':{'auto_update_check':'no','library_read_tags':'no'},'options':{},
                }))
                # An existing batch without the newer peer/expected fields.
                (cfg/'kairo-soulseek-downloads.json').write_text(json.dumps([{
                    'id':BATCH_ID,'port':13579 if managed else server.server_port,'root':download.as_posix(),'relative':'Album',
                    'folder':album.as_posix(),'layout':2,'title':'Album','requested':3,
                }]))
                (cfg/'driver.lua').write_text(DRIVER)
                t = Thread(target=server.serve_forever, daemon=True)
                t.start()
                try:
                    for reopen, changed in (('0','0'),('1','1'),('1','0')):
                        server.state['downloads'] = alternate if changed=='1' else download
                        log=cfg/('player-'+reopen+changed+'.log')
                        result = subprocess.run(
                            [MPV,'--config-dir='+str(cfg),'--load-scripts=no','--script='+str(cfg/'driver.lua'),
                             '--idle=yes','--vo=null','--ao=null','--force-window=no','--log-file='+str(log)],
                            env=dict(os.environ,KAIRO_ROOT=ROOT.as_posix(),KAIRO_REOPEN=reopen,
                                     KAIRO_MANAGED='1' if managed else '0',KAIRO_CHANGED_ROOT=changed,LOCALAPPDATA=str(cfg/'runtime'),
                                     XDG_DATA_HOME=str(cfg/'runtime')),
                            stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=46,
                        )
                        details=log.read_text(encoding='utf-8',errors='replace')
                        self.assertNotIn(KEY,details)
                        self.assertEqual(result.returncode,0,'\n'.join(line for line in details.splitlines()
                                         if '[e][driver]' in line) or details[-3400:])
                    self.assertEqual(server.state['queued'],[[NAMES[1]],[NAMES[1],NAMES[2]],[NAMES[1],NAMES[2]]])
                    self.assertEqual(Counter(server.state['stopped']),{NAMES[1]:3,NAMES[2]:1})
                    self.assertEqual((album/'01.flac').read_bytes(),bytes(18))
                    self.assertEqual(list(download.iterdir()),[album])
                    self.assertEqual(list(alternate.iterdir()),[])
                finally:
                    server.shutdown()
                    server.server_close()
                    t.join(timeout=3)


if __name__=='__main__':
    unittest.main()

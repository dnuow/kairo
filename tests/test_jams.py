"""Exercise Jams in disposable mpv profiles, locally or over a test relay."""
import argparse
from array import array
from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import wave

from tools.kairo_jam_relay import Relay

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
DRIVER = """
local root=os.getenv('JAM_FIXTURE')
local role=os.getenv('JAM_ROLE')
local util=require'mp.utils'
local function mark(name,text)
    local file=assert(io.open(root..'/'..name,'wb'))
    file:write(text or 'ok');file:close()
end
local function read_marker(name)
    local file=io.open(root..'/'..name,'rb')
    if not file then return end
    local value=file:read('*a');file:close();return value
end
local native=mp.command_native_async
local starts=0
local before_outage
mp.command_native_async=function(spec,callback)
    local args=spec.args or {}
    if role=='guest' and spec.name=='subprocess' then
        if args[#args] and args[#args]:match('/state$') and read_marker('offline') then
            mp.add_timeout(.05,function() callback(false,nil) end)
            return -1
        end
        if args[#args] and args[#args]:match('/live%.m3u8$') then
            starts=starts+1
            table.insert(args,2,'--ao=null')
            table.insert(args,2,'--script='..root..'/decoded.lua')
            table.insert(args,2,'--script-opts=jam_probe_index='..starts)
            table.insert(args,2,'--log-file='..root..'/listener-'..starts..'.log')
        end
    end
    return native(spec,callback)
end
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
local X=c.X
local passed={}
local function once(key,value)
    if not passed[key] then passed[key]=true;mark(key,value) end
end
local function serve()
    local room=X.jam_room()
    if not room then return end
    if room.encoder and room.encoder.sent_list then
        once('invite',room.invite)
        once('host-playing')
    end
    if read_marker('interactive') and not room.interactive then X.jam_toggle_queue() end
    if read_marker('pause') and not passed.pause then once('pause');mp.set_property_bool('pause',true) end
    if read_marker('resume') and not passed.resume then once('resume');mp.set_property_bool('pause',false) end
    if read_marker('seek') and not passed.seek then once('seek');mp.commandv('seek',15,'absolute','exact') end
    if read_marker('skip') and not passed.skip then once('skip');mp.commandv('playlist-play-index',1) end
end
local function consume()
    local room=X.jam_room()
    if not room then if passed.joined then once('guest-ended') end;return end
    once('joined')
    once('guest-url',room.url)
    if room.offline and not room.listener and not before_outage then
        before_outage=starts
        once('disconnected')
    end
    local state=room.state
    if state.status=='paused' and not room.listener then once('guest-paused') end
    if state.interactive and state.status=='playing' and not room.offline and state.queue and #state.queue>=3 then
        if not passed.add then
            once('add');X.jam_queue('add',state.queue[1].id)
        elseif #state.queue==4 and not passed.move then
            once('move');X.jam_queue('up',state.queue[3].id)
        elseif #state.queue==4 and state.queue[2].title=='Gamma' and not passed.queue then
            once('queue')
        end
    end
    if read_marker('reconnect-test') and passed.queue and read_marker('decoded-1') and not passed.drop then
        once('drop')
        mark('offline')
        mp.add_timeout(3,function() os.remove(root..'/offline') end)
    end
    if before_outage and not room.offline and room.listener and read_marker('decoded-'..starts) and starts>before_outage then
        once('reconnected')
    end
end
if role=='host' then
    mp.register_event('file-loaded',function()
        if not passed.started then
            once('started')
            if os.getenv('JAM_NATIVE')=='1' then
                X.jam_open()
                c.get_list()[1].fn()
                assert(c.mode=='jams','Start Jam must not prompt for setup')
            else X.jam_start(os.getenv('JAM_RELAY')) end
        end
    end)
else
    mp.add_timeout(.4,function() X.jam_join(os.getenv('JAM_INVITE')) end)
end
mp.add_periodic_timer(.15,function()
    if read_marker('exit') then
        X.jam_leave()
        mp.add_timeout(1,function() mp.commandv('quit') end)
        return
    end
    if role=='host' then serve() else consume() end
end)
"""
DECODED = """
local root=os.getenv('JAM_FIXTURE')
local index=assert((mp.get_property_native('script-opts') or {}).jam_probe_index)
local count=0
mp.observe_property('time-pos','number',function(_,t)
    if not t then return end
    count=count+1
    if count==8 then
        local file=assert(io.open(root..'/decoded-'..index,'wb'))
        file:write(tostring(t));file:close()
    end
end)
"""


def api(url, body=None):
    payload = json.dumps(body).encode() if body is not None else None
    req = Request(url, data=payload, headers={"Content-Type": "application/json"})
    with urlopen(req, timeout=6) as result:
        return json.load(result)


@contextmanager
def player(root, role, **params):
    root.mkdir(parents=True, exist_ok=True)
    cfg = root / "config"
    cfg.mkdir()
    shutil.copytree(ROOT / "scripts", cfg / "scripts")
    shutil.copytree(ROOT / "kairo-modules", cfg / "kairo-modules")
    if params.get("JAM_NATIVE") == "1":
        asset = "kairo-jams-peer.exe" if os.name == "nt" else "kairo-jams-peer"
        shutil.copy2(os.environ["KAIRO_JAMS_TEST_PEER"], cfg / "kairo-modules" / "system" / "assets" / asset)
    (cfg / "kairo-runtime.json").write_text(json.dumps({"mpv": MPV, "ffmpeg": shutil.which("ffmpeg")}))
    (cfg / "kairo-preferences.json").write_text(json.dumps({"ui": {
        "auto_update_check": "no", "discord_enabled": "no", "lastfm_enabled": "no",
        "music_mode": "no", "sounds": "no", "restore_playback": "no"
    }}))
    driver = root / "driver.lua"
    driver.write_text(DRIVER, encoding="utf-8")
    (root / "decoded.lua").write_text(DECODED, encoding="utf-8")
    media = []
    if role == "host":
        for title, frequency in (("Alpha",440), ("Beta",550), ("Gamma",660)):
            track = root / f"{title}.wav"
            pattern = array("h", (int(1300*math.sin(2*math.pi*frequency*n/8000)) for n in range(8000)))
            with wave.open(str(track), "wb") as tone:
                tone.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                tone.writeframes(pattern.tobytes()*120)
            media.append(str(track))
    tmp = root / "spool"
    tmp.mkdir()
    env = dict(os.environ, JAM_FIXTURE=root.as_posix(), JAM_ROLE=role, TEMP=str(tmp), TMPDIR=str(tmp), **params)
    process = subprocess.Popen(
        [MPV, "--config-dir="+str(cfg), "--load-scripts=no", "--ao=null", "--vo=null",
         "--idle=yes", "--force-window=no", "--loop-file=inf" if role == "host" else "--loop-file=no",
         "--script="+str(driver), "--log-file="+str(root/"player.log"), *media],
        env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        yield
    finally:
        (root / "exit").touch()
        try:
            process.wait(6)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(3)


def wait_until(predicate, label, timeout=20):
    end = time.monotonic()+timeout
    while time.monotonic()<end:
        if value := predicate():
            return value
        time.sleep(.12)
    raise AssertionError(f"Timed out waiting for {label}")


@unittest.skipUnless(MPV and shutil.which("curl") and shutil.which("ffmpeg"),"mpv, curl and FFmpeg required")
class Jams(unittest.TestCase):
    def test_real_players_queue_transport_and_reconnect(self):
        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-jams-") as tmp:
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            try:
                root = Path(tmp)
                self.exercise(root, f"http://127.0.0.1:{relay.server_port}")
            finally:
                relay.shutdown()
                server.join()

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_bundled_iroh_players_and_reconnect(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jams-iroh-") as tmp:
            self.exercise(Path(tmp), None)

    def exercise(self, root, base):
        host, guest = root/"host", root/"guest"
        host_opts = {"JAM_RELAY":base} if base else {"JAM_NATIVE":"1"}
        guest_opts = {} if base else {"JAM_NATIVE":"1"}
        with player(host, "host", **host_opts):
            wait_until((host/"invite").exists,"host delivering AAC audio",30)
            invite = (host/"invite").read_text()
            if not base:
                self.assertTrue(invite.startswith("kairo-jam:v1:endpoint"))
            with player(guest, "guest", JAM_INVITE=invite, **guest_opts):
                wait_until((guest/"decoded-1").exists,"native guest decoding",30)
                url = (guest/"guest-url").read_text()
                state = api(url+"/state")
                self.assertFalse(state["interactive"])
                self.assertEqual(state["status"], "playing")
                self.assertEqual([row["title"] for row in state["queue"]], ["Alpha", "Beta", "Gamma"])
                with self.assertRaises(HTTPError) as denied:
                    api(url+"/queue", {"action":"add", "revision":state["revision"], "id":state["queue"][0]["id"]})
                with denied.exception as response:
                    self.assertEqual(response.code, 403)
                if not base:
                    with self.assertRaises(HTTPError) as denied_create:
                        api(url.split("/api/jams/")[0]+"/api/jams/rooms", {})
                    with denied_create.exception as response:
                        self.assertEqual(response.code, 404)
                (host/"interactive").touch()
                wait_until((guest/"queue").exists,"guest append and reorder")
                (guest/"reconnect-test").touch()
                wait_until((guest/"reconnected").exists,"native guest reconnection")
                (host/"pause").touch()
                wait_until((guest/"guest-paused").exists,"guest stopped on host pause")
                (host/"resume").touch()
                wait_until((guest/"decoded-3").exists,"guest resumed on new stream")
                (host/"seek").touch()
                wait_until((guest/"decoded-4").exists,"guest decoded after host seek")
                (host/"skip").touch()
                wait_until((guest/"decoded-5").exists,"guest decoded new track")
                self.assertEqual(api(url+"/state")["queue"][1]["place"], "current")
                (host/"exit").touch()
                wait_until((guest/"guest-ended").exists,"guest noticed host closing")
        self.assertFalse(list((host/"spool").glob("kairo-jam-*")))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", type=Path)
    parser.add_argument("--guest", type=Path)
    args, other = parser.parse_known_args()
    if args.host:
        with player(args.host, "host", JAM_RELAY=os.environ["JAM_RELAY"]):
            wait_until((args.host/"invite").exists,"host streaming",30)
            (args.host/"interactive").touch()
            print("Host ready", flush=True)
            wait_until((args.host/"exit").exists,"release test host",600)
    elif args.guest:
        with player(args.guest, "guest", JAM_INVITE=os.environ["JAM_INVITE"]):
            (args.guest/"reconnect-test").touch()
            wait_until((args.guest/"queue").exists,"cross-network queue append and move",40)
            wait_until((args.guest/"reconnected").exists,"cross-network reconnect and audio decode",40)
            print("Guest decoded audio, edited the queue and decoded audio again after reconnect", flush=True)
    else:
        unittest.main(argv=[__file__,*other])


if __name__ == "__main__":
    main()

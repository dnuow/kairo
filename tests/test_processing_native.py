"""Exercise shipped neural shaders in real gpu-next on local and HTTP media.

Set KAIRO_REQUIRE_GPU_TEST=1 in release gates. Without it only an unavailable
display/runtime may skip; a shader, lifecycle or processing assertion fails.
"""
from contextlib import contextmanager
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
FFMPEG = shutil.which("ffmpeg.exe") or shutil.which("ffmpeg")
REQUIRED = os.getenv("KAIRO_REQUIRE_GPU_TEST") == "1"

DRIVER = r"""
local mp=require 'mp'
local utils=require 'mp.utils'
local full=os.getenv('KAIRO_GPU_FULL')=='1'
local env
if full then
    env=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
    env.toast=function() end
else
env=setmetatable({mp=mp,utils=utils,X={profile_defs={{name='Original',values=nil}},
    profile_keys={'scale','dscale','cscale','deband','deband-iterations','deband-threshold','interpolation','video-sync'},
    profile_original={},media_loaded=false,audio_only=false,key=function(v) return v end},
    prefs={av_profile=os.getenv('KAIRO_GPU_PROFILE') or 'ArtCNN 16'},
    gp=function(k,d) return mp.get_property(k,d) end,
    gn=function(k,d) return mp.get_property_number(k,d) end,
    path=function(v) return mp.command_native({'expand-path',v}) end,
    toast=function() end,save_prefs=function() return true end},{__index=_G})
local chunk
local source=os.getenv('KAIRO_GPU_ROOT')..'/kairo-modules/system/media/processing.lua'
if setfenv then chunk=assert(loadfile(source));setfenv(chunk,env)
else chunk=assert(loadfile(source,'t',env)) end
chunk()
end
local X=env.X
local user=env.path('~~/user.glsl')
local anime=env.prefs.av_profile=='Anime4K A'
local phase,done=1,false
local results={}
local native=anime and 'active' or 'inactive'
local expected={'active','active','bypassed','active',native,'bypassed',native,'active'}
local function finish(err)
    if done then return end
    done=true
    local out={ok=not err,error=err,phases=results}
    local file=assert(io.open(os.getenv('KAIRO_GPU_RESULT'),'wb'))
    file:write(utils.format_json(out));file:close()
    mp.commandv('quit',err and '1' or '0')
end
mp.add_hook('on_preloaded',50,function()
    -- Model file-local settings from a resolver or a per-source profile.
    mp.set_property('file-local-options/scale','bilinear')
    mp.set_property('file-local-options/video-unscaled','no')
    mp.set_property_native('file-local-options/glsl-shaders',{user})
end)
if not full then
    mp.register_event('start-file',function() X.media_loaded=false;X.processing_start_file() end)
    mp.register_event('video-reconfig',function() X.processing_media_loaded() end)
end
local inspect
local function later(tries)
    mp.add_timeout(.3,function()
        if done then return end
        local ok,err=pcall(inspect,tries)
        if not ok then finish(tostring(err)) end
    end)
end
inspect=function(tries)
    local state=X.processing_status()
    local passes=mp.get_property_native('vo-passes')
    local neural,upscale,restoration=0,0,0
    for _,pass in ipairs(type(passes)=='table' and passes.fresh or {}) do
        local desc=tostring(pass.desc)
        if desc:find(anime and 'Anime4K' or 'ArtCNN C4F16',1,true) then neural=neural+1 end
        if desc:find('Upscale-CNN-x2',1,true) then upscale=upscale+1 end
        if desc:find('Restore-CNN',1,true) then restoration=restoration+1 end
    end
    local valid=state.state==expected[phase] and ((expected[phase]=='active')==(neural>0)) and state.passes==neural
    local bypass=phase==3 or phase==6
    if anime then valid=valid and ((bypass or phase==5 or phase==7)==(upscale==0)) and (bypass or restoration>0)
        and state.upscale_passes==upscale and state.restoration_passes==restoration and state.upscaling==(upscale>0) end
    if not valid and tries<25 then later(tries+1);return end
    assert(valid,'phase '..phase..': '..utils.format_json(state)..' / neural passes '..neural)
    assert(state.renderer=='gpu-next','The real gpu-next renderer is required')
    local shaders=mp.get_property_native('glsl-shaders')
    assert(shaders[1]==user,'User shader was removed')
    assert(#shaders==(bypass and 1 or anime and 7 or 2),'Unexpected shader chain')
    if not bypass then assert(mp.get_property('scale')=='ewa_lanczossharp','File-local settings replaced the selected profile') end
    if phase==2 or phase==3 or phase==5 or phase==6 then
        mp.commandv('screenshot-to-file',env.path('~~/phase-'..phase..'.png'),'window')
    end
    results[#results+1]={phase=phase,status=state,neural_passes=neural,upscale_passes=upscale,
        restoration_passes=restoration,shaders=shaders,path=mp.get_property('path')}
    local completed=phase;phase=phase+1
    if completed==1 then mp.commandv('loadfile',os.getenv('KAIRO_GPU_WEB'),'replace')
    elseif completed==2 then X.compare_toggle();later(0)
    elseif completed==3 then X.compare_toggle();later(0)
    elseif completed==4 then mp.set_property('video-unscaled','yes');later(0)
    elseif completed==5 then X.compare_toggle();later(0)
    elseif completed==6 then X.compare_toggle();later(0)
    elseif completed==7 then mp.commandv('loadfile',os.getenv('KAIRO_GPU_LOCAL'),'replace')
    else finish() end
end
mp.register_event('file-loaded',function()
    if not full then X.media_loaded=true;X.processing_media_loaded() end
    later(0)
end)
mp.add_timeout(tonumber(os.getenv('KAIRO_GPU_TIMEOUT')) or 40,
    function() finish('GPU processing verification timed out') end)
"""


class QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def unavailable(message):
    if REQUIRED:
        raise AssertionError(message)
    raise unittest.SkipTest(message)


def frame_difference(first, second):
    def pixels(path):
        return subprocess.run([FFMPEG, "-v", "error", "-i", str(path), "-frames:v", "1",
                               "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"],
                              check=True, capture_output=True, timeout=10).stdout
    left, right = pixels(first), pixels(second)
    if not left or len(left) != len(right):
        raise AssertionError("Comparison screenshots must have the same dimensions")
    distance = [abs(a - b) for a, b in zip(left, right)]
    return {"mean_absolute_difference": sum(distance) / len(distance),
            "changed_channels": sum(value != 0 for value in distance), "total_channels": len(distance)}


@contextmanager
def display_environment(directory):
    env = dict(os.environ)
    if os.name == "nt" or env.get("DISPLAY") or env.get("WAYLAND_DISPLAY"):
        yield env
        return
    xvfb = shutil.which("Xvfb")
    if not xvfb:
        unavailable("gpu-next needs a display or Xvfb")
    display = None
    for candidate in range(90, 110):
        with socket.socket() as probe:
            try:
                probe.bind(("127.0.0.1", 6000 + candidate))
                display = candidate
                break
            except OSError:
                pass
    if display is None:
        unavailable("No free display for the GPU fixture")
    log = directory / "display.log"
    with log.open("wb") as output:
        # TCP also works in containers where Unix display sockets are blocked.
        process = subprocess.Popen([xvfb, ":" + str(display), "-screen", "0", "640x360x24",
                                    "-nolisten", "unix", "-nolisten", "local", "-listen", "tcp",
                                    "-ac", "-pn"], env=env, stdout=output, stderr=output)
        try:
            ready = False
            deadline = time.monotonic() + 5
            while process.poll() is None and time.monotonic() < deadline:
                try:
                    with socket.create_connection(("127.0.0.1", 6000 + display), timeout=.2):
                        ready = True
                    break
                except OSError:
                    time.sleep(.1)
            if not ready:
                unavailable("Xvfb could not create the fixture display: " + log.read_text(errors="replace")[-1500:])
            env["DISPLAY"] = "127.0.0.1:" + str(display)
            yield env
        finally:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


class ProcessingNative(unittest.TestCase):
    def test_artcnn_local_web_reload_and_comparison(self):
        self.check_profile("ArtCNN 16")

    def test_anime4k_a_local_web_reload_and_comparison(self):
        self.check_profile("Anime4K A")

    def test_full_player_anime4k_a_local_web_reopen(self):
        self.check_profile("Anime4K A", full=True)

    def test_sync_artcnn_previous_stock_file(self):
        self.check_profile("ArtCNN 16", full=True, previous_stock=True)

    def check_profile(self, profile, full=False, previous_stock=False):
        if not MPV or not FFMPEG:
            unavailable("mpv and FFmpeg are required for the GPU processing fixture")
        with tempfile.TemporaryDirectory(prefix="kairo-processing-") as temporary:
            root = Path(temporary)
            shaders = root / "kairo-shaders"
            shutil.copytree(ROOT / "config/kairo-shaders", shaders)
            if full:
                shutil.copytree(ROOT / "scripts", root / "scripts")
                shutil.copytree(ROOT / "kairo-modules", root / "kairo-modules",
                                ignore=shutil.ignore_patterns("kairo-jams-peer", "kairo-jams-peer.exe"))
                (root / "kairo-preferences.json").write_text(json.dumps({"ui": {
                    "av_profile": profile, "auto_update_check": "no", "discord_enabled": "no", "lastfm_enabled": "no",
                    "music_mode": "no", "sounds": "no", "restore_playback": "no", "timeline_preview": "no"}}))
            previous_bytes = None
            if previous_stock:
                stock = shaders / "ArtCNN_C4F16.glsl"
                previous_bytes = stock.read_bytes().replace(
                    b"#ifdef GL_EXT_shader_explicit_arithmetic_types_float16\n#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable",
                    b"#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable\n#ifdef GL_EXT_shader_explicit_arithmetic_types_float16")
                stock.write_bytes(previous_bytes)
            (root / "user.glsl").write_text("//!HOOK MAIN\n//!BIND HOOKED\n//!DESC User shader probe\n"
                                           "vec4 hook() { return HOOKED_tex(HOOKED_pos); }\n")
            driver = root / "driver.lua"
            driver.write_text(DRIVER, encoding="utf-8")
            source = root / "fixture.mp4"
            subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=128x72:rate=24:duration=8",
                            "-threads", "2", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p",
                            "-movflags", "+faststart", str(source)], check=True, timeout=30)
            result = root / "result.json"
            with ThreadingHTTPServer(("127.0.0.1", 0), partial(QuietHandler, directory=str(root))) as server:
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    with display_environment(root) as env:
                        env.update(KAIRO_GPU_ROOT=str(ROOT), KAIRO_GPU_PROFILE=profile, KAIRO_GPU_FULL="1" if full else "0",
                                   KAIRO_GPU_RESULT=str(result), KAIRO_GPU_LOCAL=str(source),
                                   KAIRO_GPU_WEB=f"http://127.0.0.1:{server.server_port}/fixture.mp4")
                        if os.name == "nt":
                            gpu = ["--gpu-api=d3d11", "--gpu-context=d3d11", "--d3d11-warp=yes"]
                            # A cold WARP ArtCNN pass can spend 13 seconds
                            # per DXBC variant before the first comparison.
                            gpu_timeout = 240 if profile.startswith("ArtCNN") else 90
                        else:
                            gpu = ["--gpu-api=opengl", "--gpu-context=x11egl"] if env.get("DISPLAY") else ["--gpu-api=opengl"]
                            gpu_timeout = 40
                        env["KAIRO_GPU_TIMEOUT"] = str(gpu_timeout)
                        command = [MPV, "--config-dir=" + str(root), "--load-scripts=no", "--no-osc", "--osd-level=0",
                                   "--script=" + str(driver), "--vo=gpu-next", "--gpu-sw=yes", *gpu, "--ao=null", "--hwdec=no",
                                   "--geometry=256x144", "--force-window=yes", "--idle=yes", "--pause=yes", "--keep-open=yes",
                                   "--log-file=" + str(root / "player.log"), str(source)]
                        started = time.monotonic()
                        with subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL,
                                              stderr=subprocess.PIPE, text=True, errors="replace") as proc:
                            while True:
                                remaining = started + gpu_timeout + 8 - time.monotonic()
                                if remaining <= 0:
                                    proc.kill()
                                try:
                                    _, errors = proc.communicate(timeout=max(1, min(15, remaining)))
                                    break
                                except subprocess.TimeoutExpired:
                                    elapsed = int(time.monotonic() - started)
                                    print(f"{profile} GPU check: {elapsed}s elapsed", flush=True)
                            run = subprocess.CompletedProcess(command, proc.returncode, stderr=errors)
                    log = (root / "player.log").read_text(errors="replace") if (root / "player.log").exists() else ""
                    evidence = json.loads(result.read_text()) if result.exists() else None
                    if evidence and evidence["ok"]:
                        evidence["picture_difference"] = {
                            "2x_upscale": frame_difference(root / "phase-2.png", root / "phase-3.png"),
                            "native_size": frame_difference(root / "phase-5.png", root / "phase-6.png")}
                        result.write_text(json.dumps(evidence, indent=2))
                    if output := os.getenv("KAIRO_TEST_LOG_DIR"):
                        destination = Path(output) / ("processing-native-" + ("sync-" if previous_stock else "full-" if full else "") + profile.lower().replace(" ", "-"))
                        destination.mkdir(parents=True, exist_ok=True)
                        for name in ("result.json", "player.log", "display.log", "phase-2.png", "phase-3.png", "phase-5.png", "phase-6.png"):
                            if (root / name).exists():
                                shutil.copy2(root / name, destination / name)
                    if evidence is None and any(reason in log + run.stderr for reason in (
                            "Failed to initialize a video output", "Can't open display", "Failed initializing any suitable GPU context")):
                        unavailable("The gpu-next display backend is unavailable: " + (run.stderr + log)[-2000:])
                    self.assertEqual(run.returncode, 0, (json.dumps(evidence) + run.stderr + log[-2500:])[-5000:])
                    self.assertIsNotNone(evidence, "The real GPU script did not produce its result")
                    self.assertTrue(evidence["ok"], evidence)
                    if previous_stock:
                        self.assertEqual((shaders / "ArtCNN_C4F16.glsl").read_bytes(), previous_bytes,
                                         "Sync compatibility must not rewrite the installed shader")
                        for phase in evidence["phases"]:
                            if phase["status"]["state"] != "bypassed":
                                self.assertIn("/system/assets/shaders/ArtCNN_C4F16.glsl", phase["shaders"][-1].replace("\\", "/"))
                    self.assertEqual([phase["status"]["state"] for phase in evidence["phases"]],
                                     ["active", "active", "bypassed", "active", "active" if profile=="Anime4K A" else "inactive",
                                      "bypassed", "active" if profile=="Anime4K A" else "inactive", "active"])
                    self.assertGreater(evidence["picture_difference"]["2x_upscale"]["mean_absolute_difference"], .05,
                                       "The frozen decoded frame did not visibly change with processing")
                    if profile == "Anime4K A":
                        self.assertGreater(evidence["picture_difference"]["native_size"]["changed_channels"], 0,
                                           "Anime4K restoration did not change the frozen native-size picture")
                    print("Real " + ("full player " if full else "") + profile + " gpu-next checks: " + ", ".join(
                        f"phase {phase['phase']} {phase['status']['state']} ({phase['neural_passes']} model passes, "
                        f"{phase['upscale_passes']} Anime4K enlargement, {phase['restoration_passes']} restoration)"
                        for phase in evidence["phases"]), flush=True)
                    print("Frozen-frame pixel comparison: " + json.dumps(evidence["picture_difference"]), flush=True)
                finally:
                    server.shutdown()
                    thread.join(timeout=3)


class ProcessingAssets(unittest.TestCase):
    def test_sync_and_full_shader_copies_and_upstream_identity(self):
        directory = ROOT / "kairo-modules/system/assets/shaders"
        manifest = json.loads((directory / "SHADER-MANIFEST.json").read_text())
        self.assertEqual(len(manifest["files"]), 6)
        for entry in manifest["files"]:
            with self.subTest(shader=entry["file"]):
                portable = (directory / entry["file"]).read_bytes()
                self.assertEqual(portable, (ROOT / "config/kairo-shaders" / entry["file"]).read_bytes())
                self.assertEqual(hashlib.sha256(portable).hexdigest(), entry["sha256"])
                upstream = portable.replace(
                    b"#ifdef GL_EXT_shader_explicit_arithmetic_types_float16\n#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable",
                    b"#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable\n#ifdef GL_EXT_shader_explicit_arithmetic_types_float16")
                self.assertNotEqual(portable, upstream)
                self.assertEqual(hashlib.sha256(upstream).hexdigest(), entry["upstream_sha256"],
                                 "Only the capability guard may differ from the recorded upstream asset")


if __name__ == "__main__":
    unittest.main()

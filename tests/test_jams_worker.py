"""Exercise Worker media uploads and bounded segment retention."""
from pathlib import Path
import shutil
import subprocess
import unittest

from runner_timeout import RunnerTimeout, retry_windows_timeout

ROOT = Path(__file__).resolve().parents[1]
NODE = shutil.which("node")

SCENARIO = r"""
import fs from 'node:fs';
import crypto from 'node:crypto';
if (!globalThis.crypto) globalThis.crypto = crypto.webcrypto;
const check = (value, message) => { if (!value) throw new Error(message); };
const phase = name => console.log('Worker phase: ' + name);

async function exercise() {
    phase('load relay (' + process.version + ')');
    const file = fs.readFileSync('tools/jams-worker/relay.mjs', 'utf8');
    const declaration = 'import { DurableObject } from "cloudflare:workers";';
    check(file.includes(declaration), 'Worker import fixture needs updating');
    const source = file.replace(declaration, 'class DurableObject {}');
    const { JamsRelay } = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
    const relay = new JamsRelay();
    const root = 'https://relay.invalid/api/jams/';
    const state = { status: 'playing', epoch: '1', revision: 1, interactive: true,
        playback_controls: true, media_kind: 'video',
        queue: [{ id: 1, title: 'Video', place: 'current' }],
        track: { id: 1, title: 'Video', artist: '', album: '', position: 0,
            duration: 60000, can_seek: true, live: false } };
    async function create() {
        const response = await relay.fetch(new Request(root + 'rooms', { method: 'POST', body: '{}' }));
        check(response.status === 201, 'Room creation failed');
        const room = await response.json();
        room.hostUrl = root + room.room + '/' + room.host;
        room.guestUrl = root + room.room + '/' + room.guest;
        return room;
    }
    const publish = (room, value) => relay.fetch(new Request(room.hostUrl + '/state',
        { method: 'POST', body: JSON.stringify(value) }));
    const put = (room, epoch, name, body) => relay.fetch(new Request(
        room.hostUrl + '/audio/' + epoch + '/' + name,
        { method: 'PUT', body, ...(body instanceof ReadableStream ? { duplex: 'half' } : {}) }));
    const packet = size => {
        const data = new Uint8Array(Math.floor(size / 188) * 188);
        data[0] = 0x47;
        return data;
    };
    const bytes = room => [...relay.rooms.get(room.room).segments.values()]
        .reduce((sum, data) => sum + data.length, 0);
    const manifest = numbers => '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:1\n'
        + '#EXT-X-MEDIA-SEQUENCE:' + numbers[0] + '\n'
        + numbers.map(number => '#EXTINF:1.000,\ns' + String(number).padStart(8, '0') + '.ts\n').join('');
    const room = await create();
    check((await publish(room, state)).status === 200, 'Video state rejected');
    const web = root + 'web/' + room.web;
    check(/^[a-zA-Z0-9_-]{22}$/.test(room.web), 'Invalid short invite');
    const snapshot = await (await relay.fetch(new Request(web + '/state'))).json();
    check(snapshot.track.title === 'Video' && !snapshot.host && !snapshot.web, 'Web invite should read guest state');
    check((await relay.fetch(new Request(web + '/close', {method:'POST'}))).status === 404,
        'Web invite obtained host permissions');
    check((await relay.fetch(new Request(root + 'web/' + room.web.slice(1) + '/state'))).status === 404,
        'Truncated web invite accepted');

    phase('guest video permission and invite');
    const offer = video => relay.fetch(new Request(room.guestUrl + '/queue', {method:'POST',
        body:JSON.stringify({revision:1,action:'local_video',video})}));
    const ticket = 'KS1-' + 'q'.repeat(70);
    check((await offer(ticket)).status === 403, 'Guest approval bypassed');
    const allowed = {...state,interactive:false,guest_videos:true};
    await publish(room,allowed);
    check((await offer('C:/video.mp4')).status === 400, 'Host file path accepted');
    check((await offer(ticket)).status === 202, 'Local invite rejected');
    const next = await (await publish(room,allowed)).json();
    check(next.commands[0]?.video === ticket,'Guest invite lost');
    await publish(room,state);
    phase('upload race');
    let pendingBody;
    const pending = put(room, '1', 's00000000.ts', new ReadableStream({
        start(controller) { pendingBody = controller; }
    }));
    check((await publish(room, { ...state, media_kind: undefined })).status === 200, 'Audio state rejected');
    pendingBody.enqueue(packet(1024 * 1024));
    pendingBody.close();
    check((await pending).status === 413, 'Changing media type while reading bypassed the audio segment limit');
    check(relay.mediaUploads === 0, 'Rejected upload retained its slot');
    check(bytes(room) === 0, 'Rejected upload changed stored media');
    await publish(room, state);

    phase('upload timeout and recovery');
    const nativeTimer = globalThis.setTimeout;
    let canceled = false;
    globalThis.setTimeout = (callback, delay, ...args) =>
        nativeTimer(callback, delay >= 10000 ? 25 : delay, ...args);
    try {
        const stalled = put(room, '1', 's00000001.ts', new ReadableStream({
            cancel() { canceled = true; }
        }));
        check((await put(room, '1', 's00000002.ts', packet(188))).status === 429,
            'Concurrent media uploads were not bounded');
        check((await stalled).status === 408, 'Stalled upload did not time out');
        check(canceled && relay.mediaUploads === 0, 'Timed-out upload did not cancel and release its slot');
        check((await put(room, '1', 's00000002.ts', packet(188))).status === 200,
            'A valid upload could not recover after timeout');
    } finally {
        globalThis.setTimeout = nativeTimer;
    }

    phase('protected room budget');
    check((await publish(room, { ...state, epoch: '2' })).status === 200, 'New media epoch rejected');
    const large = packet(8 * 1024 * 1024);
    for (let number = 0; number < 4; number++) {
        check((await put(room, '2', 's' + String(number).padStart(8, '0') + '.ts', large)).status === 200,
            'Valid large video segment rejected');
    }
    const initial = manifest([0, 1]);
    check((await put(room, '2', 'live.m3u8', initial)).status === 200, 'Valid playlist rejected');
    // FFmpeg resumes a frozen Watch encoder with +append_list in the same epoch.
    const marker = '#EXT-X-DISCONTINUITY';
    const published = initial + marker + '\n' + manifest([2, 3]).split('\n').slice(4).join('\n');
    check((await put(room, '2', 'live.m3u8', published)).status === 200, 'Resumed playlist rejected');
    for (const tag of [marker + ':1', '#EXT-X-KEY:METHOD=NONE']) {
        check((await put(room, '2', 'live.m3u8', published.replace(marker, tag))).status === 400,
            'Unexpected playlist tag accepted');
    }
    check((await put(room, '2', 's00000004.ts', large)).status === 503,
        'An upload exceeded the per-room media budget');
    const retained = await relay.fetch(new Request(room.guestUrl + '/audio/2/live.m3u8'));
    check(await retained.text() === published, 'Budget rejection changed the published playlist');
    const segments = relay.rooms.get(room.room).segments;
    check(segments.size === 4 && [0, 1, 2, 3].every(number =>
        segments.has('s' + String(number).padStart(8, '0') + '.ts')),
        'Budget rejection evicted a published segment');
    check(bytes(room) <= 32 * 1024 * 1024, 'Stored room media exceeds its byte budget');
    check((await put(room, '2', 'live.m3u8', manifest([1, 2, 3]))).status === 200, 'Playlist update rejected');
    check((await put(room, '2', 's00000004.ts', large)).status === 200,
        'An unprotected old segment could not be pruned for a new upload');
    check(!relay.rooms.get(room.room).segments.has('s00000000.ts'), 'Old unprotected segment was retained');

    phase('global media budget');
    const second = await create();
    check((await publish(second, { ...state, epoch: '2' })).status === 200, 'Second video room rejected');
    for (let number = 0; number < 4; number++) {
        check((await put(second, '2', 's' + String(number).padStart(8, '0') + '.ts', large)).status === 200,
            'Valid media within the global byte budget rejected');
    }
    const third = await create();
    check((await publish(third, { ...state, media_kind: undefined, epoch: '2' })).status === 200,
        'Audio room rejected');
    check((await put(third, '2', 's00000000.ts', packet(96 * 1024))).status === 503,
        'An upload exceeded the global media byte budget');
    check(bytes(room) + bytes(second) + bytes(third) <= 64 * 1024 * 1024,
        'Retained segments exceed the global byte budget');
    check(relay.mediaUploads === 0, 'Capacity rejection leaked the upload slot');
    check((await relay.fetch(new Request(web + '/audio/2/live.m3u8'))).status === 200, 'Playlist inaccessible by invite');
    check((await relay.fetch(new Request(room.hostUrl + '/close', {method:'POST'}))).ok, 'Close failed');
    check((await relay.fetch(new Request(web + '/state'))).status === 404, 'Closed room still reachable by invite');
    phase('complete');
    console.log('Worker upload race, timeout recovery and protected segment budgets passed');
}

try { await exercise(); }
catch (error) { console.error(error.message); process.exitCode = 1; }
"""


def output_tail(value, limit=4000):
    value = (value or "")[-limit:]
    return value.decode("utf-8", errors="replace") if isinstance(value, bytes) else value


@unittest.skipUnless(NODE, "Node is required for the Worker relay regression")
class WorkerMedia(unittest.TestCase):
    @retry_windows_timeout
    def test_upload_races_timeouts_and_protected_segment_budgets(self):
        try:
            result = subprocess.run(
                [NODE, "--input-type=module", "--eval", SCENARIO], cwd=ROOT,
                text=True, capture_output=True, timeout=20,
            )
        except subprocess.TimeoutExpired as error:
            # A stalled assertion or an unfinished upload must fail immediately.
            if "protected segment budgets passed" in output_tail(error.stdout) and not error.stderr:
                raise RunnerTimeout("Node did not exit after completing the Worker checks") from None
            try:
                info = subprocess.run([NODE, "--version"], text=True, capture_output=True, timeout=3)
                version = output_tail(info.stdout or info.stderr, 160).strip() or f"exit {info.returncode}"
            except (OSError, subprocess.TimeoutExpired) as version_error:
                version = f"unavailable ({type(version_error).__name__})"
            raise self.failureException(
                f"Worker scenario exceeded 20 seconds; Node {version}\n"
                f"stdout (tail):\n{output_tail(error.stdout)}\n"
                f"stderr (tail):\n{output_tail(error.stderr)}"
            ) from None
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-4000:])
        self.assertIn("protected segment budgets passed", result.stdout)


if __name__ == "__main__":
    unittest.main()

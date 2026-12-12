"""Exercise bounded Watch readiness, stream retention, and quality metadata."""
from copy import deepcopy
import json
from pathlib import Path
import shutil
import subprocess
import threading
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from tools.kairo_jam_relay import MAX_GUESTS, Relay, RequestError, Room, checked_state


ROOT = Path(__file__).resolve().parents[1]
QUALITY = {'profile': 'high', 'mode': 'Auto', 'reason': 'initial', 'width': 1920,
           'height': 1080, 'fps': 59.94, 'video_kbps': 48000, 'audio_kbps': 192}
STATE = {'status': 'playing', 'epoch': '1', 'revision': 1, 'interactive': False,
         'playback_controls': True, 'media_kind': 'video', 'quality': QUALITY,
         'clock': {'source_start': 0, 'offset': 10000, 'presentation_position': 1200,
                   'paused': False, 'version': 1},
         'queue': [{'id': 1, 'title': 'First video', 'place': 'current'},
                   {'id': 2, 'title': 'Second video', 'place': 'next'}],
         'track': {'id': 1, 'title': 'First video', 'artist': '', 'album': '',
                   'position': 1200, 'duration': 60000, 'can_seek': True, 'live': False}}
FEEDBACK = {'epoch': '1', 'track_id': 1, 'sequence': 1, 'ready': True,
            'buffer_ms': 1200, 'position': 1100, 'starved': False}
MANIFEST = b'#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:0.500,\ns00000000.ts\n'


def request(url, body=None, method=None, listener=None):
    headers = {}
    if isinstance(body, dict):
        body = json.dumps(body).encode('utf-8')
        headers['Content-Type'] = 'application/json'
    if listener is not None:
        headers['X-Kairo-Jam-Listener'] = listener
    try:
        response = urlopen(Request(url, body, headers, method=method), timeout=5)
    except HTTPError as error:
        response = error
    with response:
        payload = response.read()
        return response.status, json.loads(payload) if 'json' in response.headers.get('Content-Type', '') else payload


class WatchFeedback(unittest.TestCase):
    def test_optional_delivery_samples_are_bounded_and_expire(self):
        room = Room(state=deepcopy(STATE), touched=1)
        room.receive_feedback(FEEDBACK, 'listener-00000001', 1)
        self.assertNotIn('delivery_kbps', room.watch_feedback(1))
        for rate in (0, -1, True, 1000001, '5000'):
            with self.assertRaises(RequestError):
                room.receive_feedback(dict(FEEDBACK, delivery_kbps=rate), 'listener-00000002', 1)
        for i, rate in enumerate((15000, 6200), 2):
            room.receive_feedback(dict(FEEDBACK, delivery_kbps=rate), f'listener-{i:08}', 2)
        self.assertEqual(room.watch_feedback(2)['delivery_kbps'], 6200)
        self.assertNotIn('delivery_kbps', room.watch_feedback(7))

    def test_feedback_is_bounded_current_and_expires_without_extending_host_lease(self):
        room = Room(state=deepcopy(STATE), touched=1)
        for index in range(MAX_GUESTS):
            room.receive_feedback(FEEDBACK, f'listener-{index:08}', 2)
        with self.assertRaises(RequestError) as error:
            room.receive_feedback(FEEDBACK, 'listener-over-capacity', 2)
        self.assertEqual(error.exception.status, 503)
        self.assertEqual(len(room.feedback), MAX_GUESTS)
        self.assertEqual(room.watch_feedback(2)['ready'], MAX_GUESTS)
        with self.assertRaises(RequestError) as error:
            room.receive_feedback({**FEEDBACK, 'ready': False}, 'listener-00000000', 3)
        self.assertEqual(error.exception.status, 409)
        self.assertTrue(room.feedback['listener-00000000']['ready'])
        room.receive_feedback({**FEEDBACK, 'sequence': 2, 'ready': False,
                               'buffer_ms': 100, 'starved': True}, 'listener-00000000', 3)
        result = room.watch_feedback(3)
        self.assertEqual(result['ready'], MAX_GUESTS - 1)
        self.assertEqual(result['min_buffer_ms'], 100)
        self.assertTrue(result['starved'])
        self.assertEqual(room.watch_feedback(7)['count'], 0)
        self.assertEqual(room.feedback, {})
        self.assertEqual(room.touched, 1)

    def test_large_layout_compressed_only_on_request(self):
        import gzip
        with Relay(('127.0.0.1', 0)) as relay:
            thread = threading.Thread(target=relay.serve_forever, daemon=True)
            thread.start()
            try:
                root = f'http://127.0.0.1:{relay.server_port}/api/jams/'
                _, keys = request(root + 'rooms', {})
                base = root + keys['room'] + '/'
                host, guest = base + keys['host'], base + keys['guest']
                sub = {'epoch': '1', 'primary': {'id': 2, 'cues': []}}
                self.assertEqual(request(host + '/state', dict(STATE, subtitles=sub))[0], 200)
                self.assertTrue(request(guest + '/state')[1]['delivery_feedback'])
                raw = b'[Script Info]\n[Events]\n' + (b'Dialogue: ' + b'a' * 280 + b'\n') * 8500
                suffix = '/layout/1/primary'
                headers = {'X-Kairo-Subtitle': '2'}
                with urlopen(Request(host + suffix, raw, headers, method='PUT'), timeout=5) as result:
                    self.assertEqual(result.status, 200)
                with urlopen(Request(guest + suffix, headers=headers), timeout=5) as result:
                    self.assertEqual(result.read(), raw)
                headers['Accept-Encoding'] = 'gzip'
                with urlopen(Request(guest + suffix, headers=headers), timeout=5) as result:
                    self.assertEqual(result.headers['Content-Encoding'], 'gzip')
                    self.assertEqual(gzip.decompress(result.read()), raw)
            finally:
                relay.shutdown()
                thread.join()

    def test_guest_only_transport_accepts_readiness_without_playback_permission(self):
        with Relay(('127.0.0.1', 0)) as relay, Relay(('127.0.0.1', 0), guest_of=relay) as public:
            threads = [threading.Thread(target=server.serve_forever, daemon=True) for server in (relay, public)]
            for thread in threads:
                thread.start()
            try:
                root = f'http://127.0.0.1:{relay.server_port}/api/jams/'
                _, keys = request(root + 'rooms', {})
                host = root + keys['room'] + '/' + keys['host']
                guest = f'http://127.0.0.1:{public.server_port}/api/jams/' + keys['room'] + '/' + keys['guest']
                self.assertEqual(request(host + '/state', STATE)[0], 200)
                self.assertEqual(request(guest + '/feedback', FEEDBACK)[0], 400)
                self.assertEqual(request(guest + '/feedback', FEEDBACK, listener='guest-listener-000')[0], 202)
                self.assertEqual(request(guest + '/queue', {'id': 1, 'revision': 1, 'action': 'pause'})[0], 403)
                _, reply = request(host + '/state', STATE)
                self.assertEqual(reply['watch_feedback']['count'], 1)
                self.assertEqual(reply['watch_feedback']['ready'], 1)
                self.assertEqual(request(host + '/feedback', FEEDBACK, listener='host-listener-000')[0], 404)
                self.assertEqual(request(guest + '/feedback', {**FEEDBACK, 'epoch': '2'}, listener='guest-listener-000')[0], 409)
                self.assertEqual(request(guest + '/feedback', {**FEEDBACK, 'track_id': 2}, listener='guest-listener-000')[0], 409)
                for field, value in [('sequence', True), ('position', -1), ('buffer_ms', 60001), ('ready', 'yes')]:
                    self.assertEqual(request(guest + '/feedback', {**FEEDBACK, field: value}, listener='guest-listener-000')[0], 400)
                self.assertEqual(request(guest + '/feedback', {**FEEDBACK, 'url': 'file:///private'}, listener='guest-listener-000')[0], 400)
            finally:
                for server in (public, relay):
                    server.shutdown()
                for thread in threads:
                    thread.join()

    def test_native_pause_retains_stream_and_epoch_transition_discards_feedback(self):
        with Relay(('127.0.0.1', 0)) as relay:
            thread = threading.Thread(target=relay.serve_forever, daemon=True)
            thread.start()
            try:
                root = f'http://127.0.0.1:{relay.server_port}/api/jams/'
                _, keys = request(root + 'rooms', {})
                host = root + keys['room'] + '/' + keys['host']
                guest = root + keys['room'] + '/' + keys['guest']
                request(host + '/state', STATE)
                self.assertEqual(request(host + '/audio/1/s00000000.ts', b'G' + bytes(187), 'PUT')[0], 200)
                self.assertEqual(request(host + '/audio/1/live.m3u8', MANIFEST, 'PUT')[0], 200)
                request(guest + '/feedback', FEEDBACK, listener='guest-listener-000')
                paused = {**STATE, 'status': 'paused', 'clock': {**STATE['clock'], 'paused': True}}
                self.assertEqual(request(host + '/state', paused)[0], 200)
                self.assertEqual(request(guest + '/audio/1/live.m3u8')[1], MANIFEST)
                _, snapshot = request(guest + '/state')
                self.assertTrue(snapshot['clock']['paused'])
                self.assertEqual(snapshot['quality'], QUALITY)
                self.assertGreaterEqual(snapshot['state_age_ms'], 0)
                _, reply = request(host + '/state', {**paused, 'epoch': '2'})
                self.assertEqual(reply['watch_feedback']['count'], 0)
                self.assertEqual(request(guest + '/audio/1/live.m3u8')[0], 404)
            finally:
                relay.shutdown()
                thread.join()

    def test_quality_and_presentation_clock_reject_unsafe_or_ambiguous_values(self):
        self.assertEqual(checked_state(STATE)['quality'], QUALITY)
        for field, value in [('fps', float('nan')), ('fps', float('inf')), ('fps', True),
                             ('width', -1), ('height', 16385), ('profile', 'custom'), ('reason', 'https://private')]:
            with self.subTest(field=field, value=value), self.assertRaises(RequestError):
                checked_state({**STATE, 'quality': {**QUALITY, field: value}})
        for field, value in [('paused', 'yes'), ('presentation_position', -1), ('version', True)]:
            with self.subTest(field=field), self.assertRaises(RequestError):
                checked_state({**STATE, 'clock': {**STATE['clock'], field: value}})

    @unittest.skipUnless(shutil.which('node'), 'Node is required for Worker parity')
    def test_worker_feedback_and_paused_stream_follow_native_contract(self):
        scenario = r'''
import fs from 'node:fs';
import crypto from 'node:crypto';
globalThis.crypto ??= crypto.webcrypto;
const source = fs.readFileSync('tools/jams-worker/relay.mjs', 'utf8')
  .replace('import { DurableObject } from "cloudflare:workers";', 'class DurableObject {}');
const {JamsRelay} = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
const relay = new JamsRelay();
const state = JSON.parse(process.env.WATCH_STATE);
const feedback = JSON.parse(process.env.WATCH_FEEDBACK);
const check = (value, message) => { if (!value) throw new Error(message); };
const root = 'https://relay.invalid/api/jams/';
const call = (url, body, method, listener) => relay.fetch(new Request(url, {
  method: method ?? (body === undefined ? 'GET' : 'POST'),
  headers: listener ? {'X-Kairo-Jam-Listener': listener} : {},
  ...(body !== undefined ? {body: typeof body === 'object' && !(body instanceof Uint8Array) ? JSON.stringify(body) : body} : {})
}));
const keys = await (await call(root + 'rooms', {})).json();
const host = root + keys.room + '/' + keys.host;
const guest = root + keys.room + '/' + keys.guest;
check((await call(host + '/state', state)).status === 200, 'State rejected');
check((await call(guest + '/feedback', feedback)).status === 400, 'Missing identity accepted');
check((await call(guest + '/feedback', feedback, undefined, 'guest-listener-000')).status === 202, 'Feedback rejected');
check((await call(guest + '/feedback', feedback, undefined, 'guest-listener-000')).status === 409, 'Duplicate sequence accepted');
check((await call(guest + '/feedback', {...feedback, track_id: 2}, undefined, 'guest-listener-000')).status === 409, 'Stale track accepted');
check((await call(guest + '/queue', {action: 'pause', id: 1, revision: 1})).status === 403, 'Feedback changed permissions');
const update = await (await call(host + '/state', state)).json();
check(update.watch_feedback.ready === 1 && update.watch_feedback.min_buffer_ms === 1200, 'Feedback aggregation changed');
const packet = new Uint8Array(188); packet[0] = 0x47;
check((await call(host + '/audio/1/s00000000.ts', packet, 'PUT')).status === 200, 'Segment rejected');
const manifest = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:0.500,\ns00000000.ts\n';
check((await call(host + '/audio/1/live.m3u8', manifest, 'PUT')).status === 200, 'Manifest rejected');
const paused = {...state, status: 'paused', clock: {...state.clock, paused: true}};
check((await call(host + '/state', paused)).status === 200, 'Paused clock rejected');
check(await (await call(guest + '/audio/1/live.m3u8')).text() === manifest, 'Pause discarded stream');
const snapshot = await (await call(guest + '/state')).json();
check(snapshot.clock.paused && snapshot.quality.fps === 59.94 && snapshot.state_age_ms >= 0, 'Clock or quality lost');
const next = await (await call(host + '/state', {...paused, epoch: '2'})).json();
check(next.watch_feedback.count === 0, 'Epoch retained stale feedback');
check((await call(guest + '/audio/1/live.m3u8')).status === 404, 'Epoch retained old stream');
console.log('Worker readiness and retained playback passed');
'''
        import os
        result = subprocess.run([shutil.which('node'), '--input-type=module'], input=scenario,
                                text=True, encoding='utf-8', capture_output=True, cwd=ROOT,
                                env={**os.environ, 'WATCH_STATE': json.dumps(STATE),
                                     'WATCH_FEEDBACK': json.dumps(FEEDBACK)}, timeout=20)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr[-4000:])


if __name__ == '__main__':
    unittest.main()

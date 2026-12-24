import { DurableObject } from "cloudflare:workers";

const PREFIX = "/api/jams/";
const LEASE_MS = 45_000;
const GUEST_LEASE_MS = 18_000;
const FEEDBACK_LEASE_MS = 4_000;
const MAX_GUESTS = 64;
const CREATE_WINDOW_MS = 60_000;
const MAX_ROOMS = 12;
const MAX_AUDIO_BYTES = 96 * 1024;
const MAX_VIDEO_BYTES = 8 * 1024 * 1024;
const MAX_VIDEO_BUFFER = 32 * 1024 * 1024;
const MAX_MEDIA_BUFFER = 64 * 1024 * 1024;
const MAX_VIDEO_ROOMS = 2;
const COVER_BYTES = 144 * 144 * 4;
const MAX_TRACK_TIME_MS = 7 * 24 * 60 * 60 * 1000;
const EPOCH = /^[1-9][0-9]{0,8}$/;
const TOKEN = /^[A-Za-z0-9_-]{16,64}$/;
const SEGMENT = /^s[0-9]{8}\.ts$/;
const MANIFEST = "live.m3u8";
const PLACES = new Set(["past", "current", "next", "unavailable"]);
const STATUSES = new Set(["waiting", "buffering", "playing", "paused", "unsupported"]);
const PLAYBACK_ACTIONS = new Set(["play", "pause", "previous", "next", "seek"]);

class Invalid extends Error {
    constructor(status) {
        super();
        this.status = status;
    }
}

function reply(status, data = { error: status }, type = "application/json") {
    return new Response(type === "application/json" ? JSON.stringify(data) : data, {
        status,
        headers: { "Content-Type": type, "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" }
    });
}

function secret(bytes) {
    return [...crypto.getRandomValues(new Uint8Array(bytes))]
        .map(value => value.toString(16).padStart(2, "0")).join("");
}

function equal(a, b) {
    if (a.length !== b.length) return false;
    let diff = 0;
    for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
    return diff === 0;
}

function isInteger(value, minimum = 1, maximum = Number.MAX_SAFE_INTEGER) {
    return Number.isInteger(value) && value >= minimum && value <= maximum;
}

async function readBody(request, maxBytes) {
    const length = request.headers.get("Content-Length");
    if (length !== null && (!/^\d+$/.test(length) || Number(length) > maxBytes)) throw new Invalid(413);
    if (!request.body) return new Uint8Array();
    const reader = request.body.getReader();
    const chunks = [];
    let size = 0;
    const deadline = Date.now() + 30_000;
    try {
        while (true) {
            let timeout;
            let part;
            try {
                part = await Promise.race([
                    reader.read(),
                    new Promise((_, reject) => {
                        timeout = setTimeout(() => reject(new Invalid(408)), Math.max(0, deadline - Date.now()));
                    })
                ]);
            } finally {
                clearTimeout(timeout);
            }
            const { value, done } = part;
            if (done) break;
            size += value.length;
            if (size > maxBytes) {
                throw new Invalid(413);
            }
            chunks.push(value);
        }
    } catch (error) {
        reader.cancel().catch(() => {});
        throw error;
    } finally {
        reader.releaseLock();
    }
    const data = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
        data.set(chunk, offset);
        offset += chunk.length;
    }
    return data;
}

async function readJson(request) {
    try {
        const data = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(await readBody(request, 64 * 1024)));
        if (!data || typeof data !== "object" || Array.isArray(data)) throw new Invalid(400);
        return data;
    } catch (error) {
        if (error instanceof Invalid) throw error;
        if (error instanceof SyntaxError || error instanceof TypeError) throw new Invalid(400);
        throw error;
    }
}

const WATCH_NUMBERS = { speed: [250, 4000], aid: [0, 1000000], sid: [0, 1000000],
    secondary_sid: [0, 1000000], sub_delay: [-300000, 300000], secondary_sub_delay: [-300000, 300000],
    sub_pos: [0, 150], secondary_sub_pos: [0, 150] };
const WATCH_BOOLEANS = new Set(["sub_visibility", "secondary_sub_visibility"]);
const WATCH_TRACKS = { aid: "audio_tracks", sid: "subtitle_tracks", secondary_sid: "subtitle_tracks" };

function checkedFeedback(data) {
    const fields = ['epoch', 'track_id', 'sequence', 'ready', 'buffer_ms', 'position', 'starved'];
    if (!data || typeof data !== 'object' || Array.isArray(data)
        || Object.keys(data).length !== fields.length || fields.some(key => !Object.hasOwn(data, key))
        || typeof data.epoch !== 'string' || !EPOCH.test(data.epoch)
        || !isInteger(data.track_id) || !isInteger(data.sequence, 1, 2147483647)
        || typeof data.ready !== 'boolean' || typeof data.starved !== 'boolean'
        || !isInteger(data.buffer_ms, 0, 60000) || !isInteger(data.position, 0, MAX_TRACK_TIME_MS)) throw new Invalid(400);
    return Object.fromEntries(fields.map(key => [key, data[key]]));
}

function checkedQuality(data) {
    const choices = { profile: ['high', 'balanced', 'low', 'economy'],
        mode: ['Auto', 'High', 'Balanced', 'Low', 'Economy'],
        reason: ['initial', 'manual', 'network', 'encoding', 'buffering', 'recovery'] };
    const fields = [...Object.keys(choices), 'width', 'height', 'fps', 'video_kbps', 'audio_kbps'];
    if (!data || typeof data !== 'object' || Array.isArray(data)
        || Object.keys(data).length !== fields.length || fields.some(key => !Object.hasOwn(data, key))
        || Object.entries(choices).some(([key, values]) => !values.includes(data[key]))
        || !isInteger(data.width, 0, 16384) || !isInteger(data.height, 0, 16384)
        || !isInteger(data.video_kbps, 0, 96000) || !isInteger(data.audio_kbps, 0, 1024)
        || typeof data.fps !== 'number' || !Number.isFinite(data.fps) || data.fps < 0 || data.fps > 1000) throw new Invalid(400);
    return Object.fromEntries(fields.map(key => [key, data[key]]));
}

function checkedWatch(data, current = null) {
    if (!data || typeof data !== "object" || Array.isArray(data) || !Object.keys(data).length) throw new Invalid(400);
    const allowed = new Set([...Object.keys(WATCH_NUMBERS), ...WATCH_BOOLEANS]);
    if (current === null) {
        allowed.add("audio_tracks");
        allowed.add("subtitle_tracks");
        if (Object.keys(data).length !== allowed.size) throw new Invalid(400);
    }
    const result = {};
    for (const [key, value] of Object.entries(data)) {
        if (!allowed.has(key)) throw new Invalid(400);
        if (Object.hasOwn(WATCH_NUMBERS, key)) {
            if (!isInteger(value, ...WATCH_NUMBERS[key])) throw new Invalid(400);
            result[key] = value;
        } else if (WATCH_BOOLEANS.has(key)) {
            if (typeof value !== "boolean") throw new Invalid(400);
            result[key] = value;
        } else {
            let rows = value;
            if (rows && typeof rows === "object" && !Array.isArray(rows) && !Object.keys(rows).length) rows = [];
            if (!Array.isArray(rows) || rows.length > 64) throw new Invalid(400);
            const ids = new Set();
            result[key] = rows.map(track => {
                if (!track || typeof track !== "object" || !isInteger(track.id, 1, 1000000) || ids.has(track.id)) throw new Invalid(400);
                ids.add(track.id);
                const row = { id: track.id };
                for (const [name, limit] of [["title", 160], ["lang", 32], ["codec", 32]]) {
                    const text = Object.hasOwn(track, name) ? track[name] : "";
                    if (typeof text !== "string" || Array.from(text).length > limit || /[\x00-\x1f\x7f]/.test(text)) throw new Invalid(400);
                    row[name] = text;
                }
                return row;
            });
        }
    }
    const merged = { ...(current ?? {}), ...result };
    for (const [key, list] of Object.entries(WATCH_TRACKS)) {
        if (merged[key] && !merged[list].some(track => track.id === merged[key])) throw new Invalid(400);
    }
    if (merged.sid && merged.sid === merged.secondary_sid) throw new Invalid(400);
    return result;
}

function checkedState(data) {
    let { queue = [], status, epoch = "", revision, interactive } = data;
    if (queue && !Array.isArray(queue) && typeof queue === "object" && !Object.keys(queue).length) queue = [];
    if (!STATUSES.has(status) || typeof epoch !== "string"
        || (epoch !== "" && !EPOCH.test(epoch)) || (status === "playing" && epoch === "")
        || !Array.isArray(queue) || queue.length > 120
        || !isInteger(revision, 1, 2147483647) || typeof interactive !== "boolean") throw new Invalid(400);
    const ids = new Set();
    const rows = queue.map(row => {
        if (!row || !isInteger(row.id) || ids.has(row.id) || typeof row.title !== "string"
            || !PLACES.has(row.place)) throw new Invalid(400);
        ids.add(row.id);
        return { id: row.id, title: Array.from(row.title).slice(0, 160).join(""), place: row.place };
    });
    const retainedVideo = data.media_kind === 'video' && typeof data.clock?.paused === 'boolean'
        && ['playing', 'paused', 'buffering'].includes(status);
    const state = { status, epoch: status === "playing" || retainedVideo ? epoch : "", revision, interactive, queue: rows };
    if (data.playback_controls === true) state.playback_controls = true;
    if (data.media_kind === "video") {
        state.media_kind = "video";
        if (data.guest_videos === true) state.guest_videos = true;
        if ("watch" in data) state.watch = checkedWatch(data.watch);
        if ("subtitles" in data) state.subtitles = checkedSubtitles(data.subtitles);
        if ("clock" in data) {
            if (!data.clock || typeof data.clock !== "object" || Array.isArray(data.clock)
                || !isInteger(data.clock.source_start, 0, MAX_TRACK_TIME_MS)
                || !isInteger(data.clock.offset, 0, 60000)) throw new Invalid(400);
            state.clock = { source_start: data.clock.source_start, offset: data.clock.offset };
            if (['presentation_position', 'paused', 'version'].some(key => key in data.clock)) {
                if (!isInteger(data.clock.presentation_position, 0, MAX_TRACK_TIME_MS)
                    || typeof data.clock.paused !== 'boolean' || !isInteger(data.clock.version, 1, 2147483647)) throw new Invalid(400);
                Object.assign(state.clock, { presentation_position: data.clock.presentation_position,
                    paused: data.clock.paused, version: data.clock.version });
            }
        }
        if ('quality' in data) state.quality = checkedQuality(data.quality);
    }
    if (data.track != null) {
        const track = data.track;
        if (!isInteger(track.id) || !rows.some(row => row.id === track.id && row.place === "current")
            || !isInteger(track.position, 0, MAX_TRACK_TIME_MS) || !isInteger(track.duration, 0, MAX_TRACK_TIME_MS)) {
            throw new Invalid(400);
        }
        state.track = { id: track.id, position: track.position, duration: track.duration };
        for (const key of ["title", "artist", "album"]) {
            if (typeof track[key] !== "string") throw new Invalid(400);
            state.track[key] = Array.from(track[key]).slice(0, 160).join("");
        }
        for (const key of ["can_seek", "live"]) {
            if (key in track) {
                if (typeof track[key] !== "boolean") throw new Invalid(400);
                state.track[key] = track[key];
            }
        }
    }
    return state;
}

function checkedSubtitles(data) {
    if (!data || typeof data !== "object" || Array.isArray(data)
        || typeof data.epoch !== "string" || !EPOCH.test(data.epoch)) throw new Invalid(400);
    const result = { epoch: data.epoch };
    for (const role of ["primary", "secondary"]) {
        if (!(role in data)) continue;
        const track = data[role];
        if (!track || typeof track !== "object" || Array.isArray(track) || !isInteger(track.id, 1, 1000000)) throw new Invalid(400);
        const title = Object.hasOwn(track, "title") ? track.title : "";
        const lang = Object.hasOwn(track, "lang") ? track.lang : "";
        if (typeof title !== "string" || Array.from(title).length > 160 || title.includes("://") || /[\x00-\x1f\x7f]/.test(title)
            || typeof lang !== "string" || lang.length > 32 || (lang !== "" && !/^[A-Za-z0-9_-]+$/.test(lang))) throw new Invalid(400);
        let cues = Object.hasOwn(track, "cues") ? track.cues : [];
        if (cues && !Array.isArray(cues) && typeof cues === "object" && !Object.keys(cues).length) cues = [];
        if (!Array.isArray(cues) || cues.length > 24) throw new Invalid(400);
        const rows = [];
        let size = 0;
        for (const cue of cues) {
            if (!cue || typeof cue !== "object" || typeof cue.text !== "string"
                || !isInteger(cue.start, -300000, MAX_TRACK_TIME_MS + 300000)
                || !isInteger(cue.end, cue.start + 1, MAX_TRACK_TIME_MS + 300000)
                || /[\x00-\x08\x0b-\x1f\x7f]/.test(cue.text)) throw new Invalid(400);
            const count = new TextEncoder().encode(cue.text).length;
            size += count;
            if (count > 2048 || size > 6144) throw new Invalid(400);
            rows.push({ start: cue.start, end: cue.end, text: cue.text });
        }
        result[role] = { id: track.id, title, lang, cues: rows };
    }
    return result;
}

class Room {
    host = secret(32);
    guest = secret(24);
    web = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(16))))
        .replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
    state = { status: "waiting", epoch: "", revision: 0, interactive: false, queue: [] };
    commands = [];
    guests = new Map();
    feedback = new Map();
    sequence = 0;
    epoch = "";
    segments = new Map();
    manifest = null;
    latest = 0;
    cover = null;

    constructor(now) {
        this.touched = now;
    }

    guestCount(now, listener) {
        for (const [id, seen] of this.guests) {
            if (now - seen >= GUEST_LEASE_MS) this.guests.delete(id);
        }
        for (const [id, sample] of this.feedback) {
            if (!this.guests.has(id) || now - sample.seen >= FEEDBACK_LEASE_MS) this.feedback.delete(id);
        }
        if (listener && TOKEN.test(listener) && (this.guests.has(listener) || this.guests.size < MAX_GUESTS)) {
            this.guests.set(listener, now);
        }
        return this.guests.size;
    }

    watchFeedback(now) {
        this.guestCount(now);
        const rows = [...this.feedback.values()].filter(value => value.epoch === this.state.epoch
            && value.track_id === this.state.track?.id);
        return { epoch: this.state.epoch, track_id: this.state.track?.id ?? 0,
            count: rows.length, ready: rows.filter(value => value.ready).length,
            min_buffer_ms: rows.length ? Math.min(...rows.map(value => value.buffer_ms)) : 0,
            min_position: rows.length ? Math.min(...rows.map(value => value.position)) : 0,
            max_position: rows.length ? Math.max(...rows.map(value => value.position)) : 0,
            starved: rows.some(value => value.starved) };
    }

    receiveFeedback(data, listener, now) {
        if (typeof listener !== 'string' || !TOKEN.test(listener)) throw new Invalid(400);
        const value = checkedFeedback(data);
        if (this.state.media_kind !== 'video' || value.epoch !== this.state.epoch
            || value.track_id !== this.state.track?.id) throw new Invalid(409);
        this.guestCount(now, listener);
        if (!this.guests.has(listener)) throw new Invalid(503);
        const old = this.feedback.get(listener);
        if (old && old.epoch === value.epoch && old.track_id === value.track_id
            && value.sequence <= old.sequence) throw new Invalid(409);
        this.feedback.set(listener, { ...value, seen: now });
    }

    snapshot(now, listener) {
        const guest_count = this.guestCount(now, listener);
        const has_cover = this.cover !== null;
        const clock = this.state.media_kind === 'video'
            ? { state_age_ms: Math.min(60000, Math.max(0, Math.round(now - this.touched))) } : {};
        if (this.state.status === "playing" && (!this.manifest || now - this.latest > 5_000)) {
            return { ...this.state, ...clock, status: "buffering", guest_count, has_cover };
        }
        return { ...this.state, ...clock, guest_count, has_cover };
    }

    publish(data, now) {
        const state = checkedState(data);
        const ack = data.ack ?? 0;
        if (!isInteger(ack, 0, this.sequence)) throw new Invalid(400);
        if (state.revision < this.state.revision) throw new Invalid(409);
        if (state.epoch !== this.state.epoch || state.track?.id !== this.state.track?.id) this.feedback.clear();
        if (this.epoch !== state.epoch) {
            this.epoch = state.epoch;
            this.segments.clear();
            this.manifest = null;
            this.latest = 0;
        }
        if (state.track?.id !== this.state.track?.id) this.cover = null;
        this.state = state;
        this.touched = now;
        this.commands = this.commands.filter(item =>
            item.sequence > ack && item.revision === state.revision &&
            (["youtube", "local_video"].includes(item.action) ? state.guest_videos : state.interactive));
        return { commands: this.commands.slice(0, 1), guest_count: this.guestCount(now),
            ...(state.media_kind === 'video' ? { watch_feedback: this.watchFeedback(now) } : {}) };
    }

    edit({ action, id, revision, position, before, settings, video }) {
        const { interactive, revision: current, queue } = this.state;
        if (action === "youtube" || action === "local_video") {
            if (this.state.media_kind !== "video" || !this.state.guest_videos) throw new Invalid(403);
            const pattern = action === "youtube" ? /^[A-Za-z0-9_-]{11}$/ : /^KS1-[A-Za-z0-9_-]{66,96}$/;
            if (typeof video !== "string" || !pattern.test(video)) throw new Invalid(400);
            if (revision !== current || this.commands.length || queue.length >= 120) throw new Invalid(409);
            this.commands.push({sequence: ++this.sequence, revision, action, video});
            return;
        }
        if (!interactive) throw new Invalid(403);
        if (revision !== current || this.commands.length) throw new Invalid(409);
        if (this.state.media_kind === "video" && ![...PLAYBACK_ACTIONS, "settings"].includes(action)) throw new Invalid(400);
        if (action === "settings") {
            const { track, status, playback_controls, watch, media_kind } = this.state;
            if (media_kind !== "video" || !playback_controls || !track || id !== track.id || !watch
                || !["paused", "playing", "buffering"].includes(status)) throw new Invalid(409);
            this.commands.push({ sequence: ++this.sequence, revision, id, action, settings: checkedWatch(settings, watch) });
            return;
        }
        if (PLAYBACK_ACTIONS.has(action)) {
            const { track, status, playback_controls } = this.state;
            const statuses = typeof this.state.clock?.paused === 'boolean'
                ? ['paused', 'playing', 'buffering'] : ['paused', 'playing'];
            if (!playback_controls || !track || id !== track.id || !statuses.includes(status)) {
                throw new Invalid(409);
            }
            if (this.state.media_kind === 'video' && ['previous', 'next'].includes(action)) {
                const index = queue.findIndex(row => row.id === id);
                const target = queue[index + (action === 'next' ? 1 : -1)];
                if (index < 0 || !target || target.place === 'unavailable') throw new Invalid(400);
            }
            const command = { revision, id, action };
            if (action === "seek") {
                if (track.duration <= 0 || track.can_seek === false || track.live === true
                    || !isInteger(position, 0, track.duration)) throw new Invalid(400);
                command.position = position;
            }
            this.commands.push({ sequence: ++this.sequence, ...command });
            return;
        }
        const index = queue.findIndex(row => row.id === id);
        if (!["add", "up", "down", "move", "select", "remove"].includes(action) || index < 0 || queue[index].place === "unavailable") {
            throw new Invalid(400);
        }
        if (action === "select" || action === "remove") {
            if (action === "select" && queue[index].place === "current") throw new Invalid(400);
            this.commands.push({ sequence: ++this.sequence, revision, id, action });
            return;
        }
        if (action === "move") {
            const command = { sequence: ++this.sequence, revision, id, action };
            if (before !== undefined) {
                if (!isInteger(before, 1, Number.MAX_SAFE_INTEGER) || before === id
                    || !queue.some(row => row.id === before && row.place !== "unavailable")) {
                    throw new Invalid(400);
                }
                command.before = before;
            }
            this.commands.push(command);
            return;
        }
        const adjacent = queue[index + (action === "up" ? -1 : 1)];
        if (action !== "add" && (queue[index].place !== "next" || adjacent?.place !== "next")) {
            throw new Invalid(400);
        }
        this.commands.push({ sequence: ++this.sequence, revision, id, action });
    }

    audio(name, data, now, otherBytes = 0) {
        if (name === MANIFEST) {
            const text = new TextDecoder().decode(data);
            const lines = text.trimEnd().split(/\r?\n/);
            const segments = lines.filter(line => line && !line.startsWith("#"));
            const tag = /^#(?:EXTM3U|EXT-X-DISCONTINUITY|EXT-X-(?:VERSION|TARGETDURATION|MEDIA-SEQUENCE|DISCONTINUITY-SEQUENCE):[0-9]+|EXTINF:[0-9]+(?:\.[0-9]+)?,)$/;
            if (lines[0] !== "#EXTM3U" || !segments.length || segments.length > 6
                || lines.some(line => line.startsWith("#") ? !tag.test(line) : !this.segments.has(line))) {
                throw new Invalid(400);
            }
            this.manifest = data;
        } else {
            const segmentLimit = this.state.media_kind === "video" ? MAX_VIDEO_BYTES : MAX_AUDIO_BYTES;
            if (data.length > segmentLimit) throw new Invalid(413);
            if (!data.length || data.length % 188 || data[0] !== 0x47) throw new Invalid(400);
            const segments = new Map(this.segments);
            segments.set(name, data);
            const names = [...segments.keys()].sort();
            const protectedNames = new Set(this.manifest
                ? new TextDecoder().decode(this.manifest).split(/\r?\n/).filter(value => SEGMENT.test(value)) : []);
            for (const pending of names.slice(-4)) protectedNames.add(pending);
            let bytes = [...segments.values()].reduce((sum, value) => sum + value.length, 0);
            const limit = this.state.media_kind === "video" ? MAX_VIDEO_BUFFER : 12 * MAX_AUDIO_BYTES;
            for (const old of names) {
                if (segments.size <= 12 && bytes <= limit && bytes + otherBytes <= MAX_MEDIA_BUFFER) break;
                if (!protectedNames.has(old)) {
                    bytes -= segments.get(old).length;
                    segments.delete(old);
                }
            }
            if (bytes > limit || bytes + otherBytes > MAX_MEDIA_BUFFER) throw new Invalid(503);
            this.segments = segments;
            this.latest = now;
        }
    }
}

export class JamsRelay extends DurableObject {
    rooms = new Map();
    created = new Map();
    mediaUploads = 0;

    async fetch(request) {
        try {
            const now = Date.now();
            const { method } = request;
            const path = new URL(request.url).pathname;
            const route = path.slice(PREFIX.length).split("/");
            for (const [id, room] of this.rooms) if (now - room.touched > LEASE_MS) this.rooms.delete(id);
            if (method === "POST" && path === PREFIX + "rooms") {
                const ip = request.headers.get("CF-Connecting-IP") || "local";
                for (const [address, dates] of this.created) {
                    if (now - dates.at(-1) >= CREATE_WINDOW_MS) this.created.delete(address);
                }
                const recent = (this.created.get(ip) || []).filter(date => now - date < CREATE_WINDOW_MS);
                if (recent.length >= 3) throw new Invalid(429);
                if (this.rooms.size >= MAX_ROOMS) throw new Invalid(503);
                this.created.set(ip, [...recent, now]);
                const id = secret(16);
                const room = new Room(now);
                this.rooms.set(id, room);
                return reply(201, { room: id, host: room.host, guest: room.guest, web: room.web });
            }
            // Match a guest-only capability against the bounded live room set.
            // The same request serves the media, with no link resolver or redirect.
            if (route[0] === "web") {
                if (route[1]?.length !== 22 || !TOKEN.test(route[1])) throw new Invalid(404);
                for (const [id, room] of this.rooms) {
                    if (equal(route[1], room.web)) {
                        route[0] = id;
                        route[1] = room.guest;
                        break;
                    }
                }
            }
            const [id, key, action, epoch, name] = route;
            const room = this.rooms.get(id);
            if (!room || typeof key !== "string" || !TOKEN.test(key)) throw new Invalid(404);
            const isHost = equal(key, room.host);
            if (!isHost && !equal(key, room.guest)) throw new Invalid(404);
            if (route.length === 3) {
                if (action === "state" && method === "GET" && !isHost) {
                    return reply(200, room.snapshot(now, request.headers.get("X-Kairo-Jam-Listener")));
                }
                if (action === "state" && method === "POST" && isHost) {
                    const state = await readJson(request);
                    if (this.rooms.get(id) !== room) throw new Invalid(404);
                    if (state.media_kind === "video" && room.state.media_kind !== "video"
                        && [...this.rooms.values()].filter(value => value.state.media_kind === "video").length >= MAX_VIDEO_ROOMS) {
                        throw new Invalid(503);
                    }
                    return reply(200, room.publish(state, Date.now()));
                }
                if (action === "queue" && method === "POST" && !isHost) {
                    const edit = await readJson(request);
                    if (this.rooms.get(id) !== room) throw new Invalid(404);
                    room.edit(edit);
                    return reply(202, {});
                }
                if (action === 'feedback' && method === 'POST' && !isHost) {
                    const data = await readJson(request);
                    if (this.rooms.get(id) !== room) throw new Invalid(404);
                    room.receiveFeedback(data, request.headers.get('X-Kairo-Jam-Listener'), Date.now());
                    return reply(202, {});
                }
                if (action === "close" && method === "POST" && isHost) {
                    this.rooms.delete(id);
                    return reply(200, {});
                }
            }
            if (route.length === 4 && action === "cover" && room.state.track && epoch === String(room.state.track.id)) {
                if (method === "PUT" && isHost) {
                    const cover = await readBody(request, COVER_BYTES);
                    if (this.rooms.get(id) !== room || epoch !== String(room.state.track?.id)) throw new Invalid(404);
                    if (cover.length !== COVER_BYTES) throw new Invalid(400);
                    room.cover = cover;
                    return reply(200, {});
                }
                if (method === "GET" && !isHost && room.cover) return reply(200, room.cover, "application/octet-stream");
            }
            if (route.length === 5 && action === "audio" && epoch === room.epoch && EPOCH.test(epoch)
                && (name === MANIFEST || SEGMENT.test(name))) {
                if (method === "PUT" && isHost) {
                    if (this.mediaUploads) throw new Invalid(429);
                    this.mediaUploads++;
                    try {
                        const data = await readBody(request, name === MANIFEST ? 4096
                            : room.state.media_kind === "video" ? MAX_VIDEO_BYTES : MAX_AUDIO_BYTES);
                        if (this.rooms.get(id) !== room || epoch !== room.epoch) throw new Invalid(404);
                        const otherBytes = [...this.rooms.values()].filter(value => value !== room)
                            .reduce((sum, value) => sum + [...value.segments.values()].reduce((n, bytes) => n + bytes.length, 0), 0);
                        room.audio(name, data, Date.now(), otherBytes);
                        return reply(200, {});
                    } finally {
                        this.mediaUploads--;
                    }
                }
                if (method === "GET" && !isHost) {
                    const data = name === MANIFEST ? room.manifest : room.segments.get(name);
                    if (data) return reply(200, data, name === MANIFEST ? "application/vnd.apple.mpegurl" : "video/mp2t");
                }
            }
            throw new Invalid(404);
        } catch (error) {
            if (error instanceof Invalid) return reply(error.status);
            throw error;
        }
    }
}

export default {
    fetch(request, env) {
        const path = new URL(request.url).pathname;
        if (request.method === "GET" && path === PREFIX + "health") return reply(200, { status: "ok" });
        if (!path.startsWith(PREFIX)) return reply(404);
        return env.JAMS.getByName("relay").fetch(request);
    }
};

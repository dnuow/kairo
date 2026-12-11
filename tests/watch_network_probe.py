"""Bounded packaged Watch probe for two disposable Linux Actions runners.

Only the short-lived handoff and sanitized result JSON files are artifacts.
Player profiles, room URLs, invites in logs, and process logs stay temporary.
"""
import argparse
from contextlib import contextmanager, redirect_stderr, redirect_stdout
from dataclasses import dataclass, replace
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener, urlopen
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
MAX_JSON = 32 * 1024
MAX_ARCHIVE = 128 * 1024
MAX_SEEK_SAMPLES = 50
MAX_SEEK_DIAGNOSTICS = 24 * 1024
MAX_HOST_SAMPLES = 100
MAX_HOST_DIAGNOSTICS = 24 * 1024
SEEK_WINDOW_SECONDS = 5
MAX_ALIGNMENT_SECONDS = 1.1
MAX_PROBE_AGE = .25
MAX_OBSERVATION_GAP = 1.5
SCOPE = "linux-to-linux, packaged Iroh, outbound UDP blocked except DNS"
TOKEN_KEYS = ("GH_TOKEN", "GITHUB_TOKEN", "ACTIONS_RUNTIME_TOKEN", "ACTIONS_ID_TOKEN_REQUEST_TOKEN")


class ProbeFailure(Exception):
    pass


def require(value, message):
    if not value:
        raise ProbeFailure(message)
    return value


def atomic_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    payload = json.dumps(value, sort_keys=True) + "\n"
    require(len(payload.encode("utf-8")) <= MAX_JSON, "Probe JSON exceeds the bounded result size")
    temporary.write_text(payload, encoding="utf-8")
    temporary.replace(path)


def read_json(path):
    try:
        data = Path(path).read_bytes()
        return json.loads(data) if len(data) <= MAX_JSON else None
    except (OSError, ValueError):
        return None


def identity():
    run = os.environ.get("GITHUB_RUN_ID", "")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "")
    revision = os.environ.get("GITHUB_SHA", "")
    repository = os.environ.get("GITHUB_REPOSITORY", "")
    require(run.isdigit() and attempt.isdigit() and re.fullmatch(r"[0-9a-f]{40}", revision),
            "A workflow run, attempt and full source revision are required")
    require(re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository), "Invalid repository")
    require(os.environ.get("KAIRO_NETWORK_FORCED_TCP") == "1", "The UDP restrictions were not installed")
    peer = Path(os.environ.get("KAIRO_JAMS_TEST_PEER", ""))
    require(peer.is_file() and os.access(peer, os.X_OK), "The packaged Linux helper is required")
    digest = hashlib.sha256(peer.read_bytes()).hexdigest()
    record = read_json(peer.with_name(peer.name + ".build.json")) or {}
    require(record.get("files", {}).get(peer.name, {}).get("sha256") == digest,
            "The packaged helper differs from its build record")
    return {"schema": 1, "run_id": run, "run_attempt": attempt, "source_revision": revision,
            "repository": repository, "helper_sha256": digest, "scope": SCOPE}


def validate(value, expected, role, now=None):
    require(isinstance(value, dict), "Artifact does not contain an object")
    for key, item in expected.items():
        require(value.get(key) == item, "Artifact identity differs: " + key)
    require(value.get("role") == role, "Artifact role differs")
    if role == "handoff":
        now = time.time() if now is None else now
        expiry = value.get("expires_unix")
        require(isinstance(expiry, int) and now < expiry <= now + 600, "Invite expired or has an invalid lifetime")
        require(re.fullmatch(r"KJ2-[A-Za-z0-9_-]{66,96}", value.get("invite", "")),
                "The handoff is not a compact native invite")
    return value


def unpack_artifact(data, filename):
    require(len(data) <= MAX_ARCHIVE, "Artifact archive is too large")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        entries = archive.infolist()
        require(len(entries) == 1 and entries[0].filename == filename
                and entries[0].file_size <= MAX_JSON and not entries[0].is_dir(),
                "Artifact must contain exactly the expected JSON file")
        return json.loads(archive.read(entries[0]))


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, request, response, code, message, headers, location):
        return None


def github_get(path, archive=False):
    token = require(os.environ.get("GH_TOKEN"), "The job token is required to receive artifacts")
    request = Request("https://api.github.com" + path, headers={
        "Authorization": "Bearer " + token, "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "kairo-watch-network"})
    try:
        response = build_opener(NoRedirect()).open(request, timeout=12)
    except HTTPError as error:
        if not archive or error.code not in (301, 302, 303, 307, 308):
            raise
        location = error.headers.get("Location", "")
        parsed = urlsplit(location)
        require(parsed.scheme == "https" and parsed.hostname and not parsed.username and not parsed.password,
                "Invalid artifact download redirect")
        # The signed storage URL gets no GitHub Authorization header.
        response = urlopen(location, timeout=15)
    with response:
        data = response.read((MAX_ARCHIVE if archive else 1024 * 1024) + 1)
    if archive:
        require(len(data) <= MAX_ARCHIVE, "Artifact archive is too large")
        return data
    require(len(data) <= 1024 * 1024, "Artifact listing is too large")
    return json.loads(data)


def receive_artifact(name, filename, expected, role, deadline):
    prefix = "/repos/" + expected["repository"] + "/actions"
    while time.monotonic() < deadline:
        try:
            result = github_get(prefix + "/runs/" + expected["run_id"] + "/artifacts?per_page=100")
            for artifact in result.get("artifacts", []):
                if artifact.get("name") != name or artifact.get("expired"):
                    continue
                workflow = artifact.get("workflow_run") or {}
                require(str(workflow.get("id")) == expected["run_id"]
                        and workflow.get("head_sha") == expected["source_revision"],
                        "Artifact belongs to another workflow run or revision")
                identifier = artifact.get("id")
                require(isinstance(identifier, int) and identifier > 0, "Invalid artifact identifier")
                payload = github_get(prefix + "/artifacts/" + str(identifier) + "/zip", archive=True)
                return validate(unpack_artifact(payload, filename), expected, role)
        except HTTPError as error:
            if error.code not in (404, 429, 500, 502, 503, 504):
                raise ProbeFailure("GitHub rejected artifact retrieval (HTTP " + str(error.code) + ")") from None
        except (URLError, TimeoutError):
            pass
        time.sleep(min(3, max(0, deadline - time.monotonic())))
    raise ProbeFailure("Timed out waiting for the other runner's artifact")


def wait_for(predicate, label, deadline, limit=45):
    until = min(deadline, time.monotonic() + limit)
    while time.monotonic() < until:
        try:
            result = predicate()
            if result:
                return result
        except (OSError, ValueError, HTTPError, URLError):
            pass
        time.sleep(.15)
    raise ProbeFailure("Timed out: " + label)


def read_timed_probe(path):
    """Use the opened snapshot's mtime, never a shared mpv/Python clock origin."""
    began, wall_began = time.monotonic(), time.time_ns()
    decoded, modified = {}, None
    try:
        with Path(path).open("rb") as stream:
            data = stream.read(MAX_JSON + 1)
            modified = os.fstat(stream.fileno()).st_mtime_ns
        if len(data) <= MAX_JSON:
            value = json.loads(data)
            decoded = value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        pass
    wall_ended, observed = time.time_ns(), time.monotonic()
    age = (wall_ended - modified) / 1e9 if modified is not None else None
    if abs((wall_ended - wall_began) / 1e9 - (observed - began)) > .05:
        age = None  # A wall-clock adjustment cannot make an old probe fresh.
    return decoded, {"observed": observed, "probe_age": age}


def finite_number(value):
    return type(value) in (int, float) and math.isfinite(value)


def app_watch_observation(decoded, observation):
    """Map one actual app reply using local elapsed times, not clock origins."""
    sample = decoded.get("watch-observation") if isinstance(decoded, dict) else None
    if not isinstance(sample, dict) or not isinstance(observation, dict):
        return None
    state = sample.get("state")
    if not isinstance(state, dict):
        return None
    values = (observation.get("observed"), observation.get("probe_age"),
              sample.get("request_seconds"), sample.get("receipt_age_seconds"),
              state.get("state_age_ms"), sample.get("request_sequence"))
    if not all(finite_number(value) for value in values):
        return None
    observed, age, elapsed, received_age, state_age, sequence = values
    if (not 0 <= age <= MAX_PROBE_AGE or not 0 <= elapsed <= 5 or received_age < 0
            or state_age < 0 or sequence < 1 or sequence != int(sequence)
            or state_age / 1000 + received_age + age + .1 > 2):
        return None
    # The decoded properties precede the Lua timing snapshot by at most the
    # existing 100 ms allowance. These relative times retain that allowance
    # in watch_alignment and conservatively add the file age to its upper
    # bound. No mpv/Python or cross-runner clock origins are compared.
    responded = observed - age - received_age
    timing = dict(observation, request_started=responded - elapsed,
                  response_ended=responded, app_receipt_age_seconds=received_age,
                  app_request_sequence=sequence)
    return state, timing


def watch_alignment(state, decoded, observation):
    """Bound source minus host without assuming symmetric network transit."""
    from test_jams_web import watch_source_position
    if not isinstance(observation, dict):
        return None
    clock, watch = state.get("clock") or {}, state.get("watch") or {}
    source = watch_source_position(state, decoded)
    values = [observation.get(key) for key in ("request_started", "response_ended", "observed", "probe_age")]
    values += [state.get("state_age_ms"), clock.get("presentation_position"), watch.get("speed")]
    if source is None or not all(finite_number(value) for value in values):
        return None
    requested, responded, observed, probe_age, state_age, presentation, speed = values
    speed /= 1000
    if (not requested <= responded <= observed or not 0 <= probe_age <= MAX_PROBE_AGE
            or not 0 <= state_age <= 2000 or not .25 <= speed <= 4):
        return None
    # The server snapshot was made somewhere inside the GET interval. The
    # decoded snapshot precedes its read by its local file age plus a bounded
    # allowance for the existing 100 ms writer's property collection/write.
    host_low = presentation / 1000 + speed * (state_age / 1000 + observed - responded - probe_age - .1)
    host_high = presentation / 1000 + speed * (state_age / 1000 + observed - requested)
    return source - host_high, source - host_low


@dataclass(frozen=True)
class SeekWindow:
    identity: tuple
    started: float
    position: float
    last_observed: float
    last_position: float
    samples: int
    alignment_bound: float


def watch_seek_progress(state, decoded, previous_epoch, baseline=None, *, observation=None):
    """Require five seconds of fresh, uninterrupted, aligned decoded playback."""
    from test_jams_web import watch_source_position
    epoch = state.get("epoch")
    stream = decoded.get("path", "")
    clock = state.get("clock") or {}
    if (not epoch or epoch == previous_epoch or state.get("status") != "playing"
            or clock.get("paused") is not False or decoded.get("pause") is not False
            or decoded.get("seeking") is not False or decoded.get("paused-for-cache") is not False
            or not isinstance(stream, str) or not stream.endswith("/audio/" + str(epoch) + "/live.m3u8")):
        return None, None
    source = watch_source_position(state, decoded)
    duration = (state.get("track") or {}).get("duration")
    alignment = watch_alignment(state, decoded, observation)
    seeks = decoded.get("decoder-seek-count")
    loads = observation.get("loads") if isinstance(observation, dict) else None
    if (source is None or not finite_number(duration) or alignment is None
            or not all(finite_number(value) and value >= 0 and value == int(value) for value in (seeks, loads))
            or loads < 1 or alignment[0] < -MAX_ALIGNMENT_SECONDS or alignment[1] > MAX_ALIGNMENT_SECONDS
            or duration <= 0 or not duration / 2000 - 3 <= source <= duration / 2000 + 35):
        return None, None
    position, observed = decoded["time-pos"], observation["observed"]
    speed = state["watch"]["speed"] / 1000
    identity = (epoch, stream, seeks, loads, speed, clock.get("source_start"), clock.get("offset"))
    bound = max(abs(value) for value in alignment)
    fresh = SeekWindow(identity, observed, position, observed, position, 1, bound)
    if (baseline is None or baseline.identity != identity or position < baseline.last_position
            or not 0 < observed - baseline.last_observed <= MAX_OBSERVATION_GAP):
        return fresh, None
    baseline = replace(baseline, last_observed=observed, last_position=position,
                       samples=baseline.samples + 1, alignment_bound=max(bound, baseline.alignment_bound))
    elapsed, progress = observed - baseline.started, position - baseline.position
    if elapsed < SEEK_WINDOW_SECONDS:
        return baseline, None
    if progress < .9 * speed * elapsed:
        return fresh, None
    return baseline, {"source_seconds": round(source, 3), "decoded_progress_seconds": round(progress, 6),
                      "progress_observation_seconds": round(elapsed, 3), "qualified_samples": baseline.samples,
                      "max_alignment_error_seconds": round(baseline.alignment_bound, 6),
                      "expected_progress_seconds": round(speed * elapsed, 6)}


class SeekDiagnostics:
    """Bounded, sanitized observations from the existing seek poll only."""
    def __init__(self, previous_epoch):
        self.output = {"samples": [], "dropped": 0}
        self.previous_epoch = previous_epoch
        self.last_epoch = previous_epoch
        self.epoch_changes = 0
        self.last_signature = None
        self.last_seconds = -1

    @staticmethod
    def number(value, divisor=1):
        if type(value) in (int, float) and math.isfinite(value) and abs(value / divisor) <= 1e9:
            return round(value / divisor, 3)
        return None

    @staticmethod
    def choice(value, allowed):
        return value if isinstance(value, str) and value in allowed else None

    def record(self, seconds, state, decoded, loaded, previous_baseline, baseline, advanced, observation=None):
        from test_jams_web import watch_source_position
        epoch = state.get("epoch")
        if epoch is not None and epoch != self.last_epoch:
            self.last_epoch = epoch
            self.epoch_changes += 1
        clock = state.get("clock") or {}
        quality = state.get("quality") or {}
        app = decoded.get("watch-observation") or {}
        if not isinstance(app, dict):
            app = {}
        stream = decoded.get("path", "")
        current_stream = isinstance(stream, str) and bool(epoch) \
            and stream.endswith("/audio/" + str(epoch) + "/live.m3u8")
        source = self.number(watch_source_position(state, decoded))
        target = self.number(clock.get("presentation_position"), 1000)
        alignment = watch_alignment(state, decoded, observation)
        reset = previous_baseline is not None and (baseline is None or baseline.started != previous_baseline.started
                                                  or baseline.identity != previous_baseline.identity)
        if not loaded:
            reason = "awaiting_load"
        elif baseline is not None:
            if advanced:
                reason = "advancing"
            elif previous_baseline is None:
                reason = "baseline_started"
            elif baseline.identity[:2] != previous_baseline.identity[:2]:
                reason = "stream_changed"
            elif reset and baseline.position < previous_baseline.last_position:
                reason = "position_rewind"
            elif reset:
                reason = "window_restarted"
            else:
                reason = "awaiting_progress"
        elif not epoch or epoch == self.previous_epoch:
            reason = "old_epoch"
        elif state.get("status") != "playing":
            reason = "shared_not_playing"
        elif clock.get("paused") is not False:
            reason = "shared_clock_not_playing"
        elif decoded.get("pause") is not False:
            reason = "native_not_playing"
        elif decoded.get("seeking") is not False:
            reason = "decoder_seeking"
        elif decoded.get("paused-for-cache") is not False:
            reason = "cache_paused"
        elif not current_stream:
            reason = "awaiting_current_stream"
        elif alignment is None:
            reason = "stale_observation"
        elif alignment[0] < -MAX_ALIGNMENT_SECONDS or alignment[1] > MAX_ALIGNMENT_SECONDS:
            reason = "outside_alignment"
        else:
            reason = "source_not_eligible"
        sample = {
            "seconds": self.number(seconds), "epoch_changes": self.epoch_changes,
            "loaded": bool(loaded), "current_epoch_stream": current_stream,
            "status": self.choice(state.get("status"), {"playing", "paused", "buffering"}),
            "clock_paused": clock.get("paused") if type(clock.get("paused")) is bool else None,
            "native_paused": decoded.get("pause") if type(decoded.get("pause")) is bool else None,
            "seeking": decoded.get("seeking") if type(decoded.get("seeking")) is bool else None,
            "paused_for_cache": decoded.get("paused-for-cache") if type(decoded.get("paused-for-cache")) is bool else None,
            "cache_seconds": self.number(decoded.get("demuxer-cache-duration")),
            "source_seconds": source, "presentation_seconds": target,
            "source_minus_presentation": self.number(source - target) if source is not None and target is not None else None,
            "alignment_error_low": self.number(alignment[0]) if alignment else None,
            "alignment_error_high": self.number(alignment[1]) if alignment else None,
            "state_age_seconds": self.number(state.get("state_age_ms"), 1000),
            "probe_age_seconds": self.number((observation or {}).get("probe_age")),
            "request_seconds": self.number(observation["response_ended"] - observation["request_started"])
                if observation else None,
            "app_receipt_age_seconds": self.number((observation or {}).get("app_receipt_age_seconds")),
            "app_request_sequence": self.number((observation or {}).get("app_request_sequence")),
            "client_target_seconds": self.number(app.get("predicted_target_seconds")),
            "client_target_drift_seconds": self.number(app["predicted_target_seconds"] - source)
                if source is not None and finite_number(app.get("predicted_target_seconds")) else None,
            "native_speed": self.number(decoded.get("speed")),
            "qualified_seconds": self.number(baseline.last_observed - baseline.started) if baseline else 0,
            "decoder_seek_count": self.number(decoded.get("decoder-seek-count")),
            "quality_mode": self.choice(quality.get("mode"), {"Auto", "High", "Balanced", "Low", "Economy"}),
            "quality_profile": self.choice(quality.get("profile"), {"high", "balanced", "low", "economy"}),
            "quality_reason": self.choice(quality.get("reason"), {"initial", "manual", "network", "encoding", "buffering", "recovery"}),
            "progress_state": reason,
            "baseline_reset": reset,
        }
        signature = tuple(sample[key] for key in (
            "epoch_changes", "loaded", "current_epoch_stream", "status", "clock_paused", "native_paused",
            "seeking", "paused_for_cache", "decoder_seek_count", "quality_mode", "quality_profile",
            "quality_reason", "progress_state", "baseline_reset"))
        if signature == self.last_signature and seconds - self.last_seconds < 1:
            return
        self.last_signature, self.last_seconds = signature, seconds
        self.output["samples"].append(sample)
        while (len(self.output["samples"]) > MAX_SEEK_SAMPLES
               or len(json.dumps(self.output).encode("utf-8")) > MAX_SEEK_DIAGNOSTICS):
            self.output["samples"].pop(0)
            self.output["dropped"] += 1


class HostDiagnostics:
    """Numeric host-only time series; no cross-runner clock subtraction."""
    fields = ("seconds", "epoch", "source_seconds", "speed", "physical_pause", "requested_pause", "held",
              "guests", "feedback_count", "ready_count", "guest_min_seconds", "guest_max_seconds",
              "guest_buffer_seconds", "guest_starved", "encoder_starts", "encoder_job", "encoder_frozen",
              "encoder_finished", "upload_job", "produced_end_seconds", "published_end_seconds",
              "produced_age_seconds")
    booleans = {"physical_pause", "requested_pause", "held", "guest_starved", "encoder_job",
                "encoder_frozen", "encoder_finished", "upload_job"}
    transitions = ("epoch", "physical_pause", "requested_pause", "held", "guests", "feedback_count",
                   "ready_count", "guest_starved", "encoder_starts", "encoder_job", "encoder_frozen",
                   "encoder_finished")

    def __init__(self):
        self.output = {"time_origin": "host_driver_start", "fields": list(self.fields), "samples": [],
                       "encoder_runs": [], "sample_drops": 0, "encoder_run_drops": 0}
        self.last_seen = self.last_sample = -1
        self.last_signature = None
        self.encoder_starts = 0
        self.encoder_epoch = None
        self.encoder_run = None

    def record(self, snapshot):
        if not isinstance(snapshot, dict):
            return
        values = {key: (snapshot.get(key) if type(snapshot.get(key)) is bool else None)
                  if key in self.booleans else SeekDiagnostics.number(snapshot.get(key)) for key in self.fields}
        seconds = values["seconds"]
        if seconds is None or seconds < 0 or seconds <= self.last_seen:
            return
        self.last_seen = seconds
        event = False
        starts = values["encoder_starts"]
        started = SeekDiagnostics.number(snapshot.get("encoder_started_seconds"))
        epoch = SeekDiagnostics.number(snapshot.get("encoder_start_epoch"))
        if starts is not None and starts > self.encoder_starts and starts == int(starts):
            if started is not None and 0 <= started <= seconds and epoch is not None:
                self.encoder_run = {"encoder_start": starts, "epoch": epoch, "started_seconds": started,
                                    "resume": self.encoder_epoch == epoch,
                                    "produced_at_start": SeekDiagnostics.number(snapshot.get("start_produced_end_seconds")),
                                    "published_at_start": SeekDiagnostics.number(snapshot.get("start_published_end_seconds")),
                                    "first_production_gap_seconds": None, "first_publication_gap_seconds": None}
                self.encoder_starts, self.encoder_epoch = starts, epoch
                self.output["encoder_runs"].append(self.encoder_run)
                event = True
                if len(self.output["encoder_runs"]) > 12:
                    self.output["encoder_runs"].pop(0)
                    self.output["encoder_run_drops"] += 1
        run = self.encoder_run
        if run and values["encoder_starts"] == run["encoder_start"] and values["epoch"] == run["epoch"]:
            for edge, previous, gap in (("produced_end_seconds", "produced_at_start", "first_production_gap_seconds"),
                                        ("published_end_seconds", "published_at_start", "first_publication_gap_seconds")):
                if (run[gap] is None and values[edge] is not None
                        and (run[previous] is None or values[edge] > run[previous])):
                    run[gap] = round(seconds - run["started_seconds"], 3)
                    event = True
        signature = tuple(values[key] for key in self.transitions)
        if not event and signature == self.last_signature and seconds - self.last_sample < 1:
            return
        self.last_signature, self.last_sample = signature, seconds
        self.output["samples"].append([values[key] for key in self.fields])
        while (len(self.output["samples"]) > MAX_HOST_SAMPLES
               or len(json.dumps(self.output).encode("utf-8")) > MAX_HOST_DIAGNOSTICS):
            self.output["samples"].pop(0)
            self.output["sample_drops"] += 1


def process_tree():
    result = {}
    for path in Path("/proc").iterdir():
        if path.name.isdigit():
            try:
                fields = (path / "stat").read_text().rsplit(")", 1)[1].split()
                result[int(path.name)] = (int(fields[1]), fields[19], fields[0])
            except (OSError, IndexError, ValueError):
                pass
    return result


def descendants():
    processes = process_tree()
    selected = {os.getpid()}
    while True:
        added = {pid for pid, (parent, _, _) in processes.items() if parent in selected} - selected
        if not added:
            break
        selected.update(added)
    return {pid: processes[pid][1] for pid in selected if pid != os.getpid()}


def cleanup_verified(children):
    def remaining():
        current = process_tree()
        return [pid for pid, started in children.items() if pid in current
                and current[pid][1] == started and current[pid][2] != "Z"]
    deadline = time.monotonic() + 4
    while remaining() and time.monotonic() < deadline:
        time.sleep(.1)
    live = remaining()
    for pid in live:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    if live:
        time.sleep(.3)
        for pid in remaining():
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
    return not live


@contextmanager
def private_player_log(work):
    saved = {key: os.environ.pop(key) for key in TOKEN_KEYS if key in os.environ}
    os.environ.pop("KAIRO_TEST_LOG_DIR", None)
    try:
        with (work / "private-player.log").open("a", encoding="utf-8") as stream:
            # The reused fixture prints raw player diagnostics on failure.
            # Keep them local; only controlled result fields leave the runner.
            with redirect_stdout(stream), redirect_stderr(stream):
                yield
    finally:
        os.environ.update(saved)


def make_fixture(work):
    media = work / "network-video.mkv"
    seed = work / "network-seed.mkv"
    subtitles = []
    for name, text, language in (("primary", "Network primary", "eng"),
                                 ("secondary", "Network secondary", "por")):
        path = work / (name + ".srt")
        path.write_text("1\n00:00:00,000 --> 00:10:01,000\n" + text + "\n", encoding="utf-8")
        subtitles.append({"path": str(path), "title": text, "lang": language})
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                    "testsrc2=size=640x360:rate=24", "-f", "lavfi", "-i", "sine=frequency=440",
                    "-t", "6", "-threads", "2", "-c:v", "libx264", "-preset", "ultrafast",
                    "-crf", "26", "-g", "24", "-c:a", "aac", str(seed)],
                   check=True, timeout=30, capture_output=True)
    # Stream-copy a short seed: keep a long seekable source without encoding
    # ten minutes of synthetic frames during runner setup.
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-stream_loop", "-1", "-i", str(seed),
                    "-t", "600", "-c", "copy", str(media)],
                   check=True, timeout=30, capture_output=True)
    seed.unlink()
    setup = work / "source-setup.json"
    atomic_json(setup, {"url": str(media), "subtitles": subtitles,
                        "properties": {"sid": 1, "secondary-sid": 2}})
    return media, setup


def run_host(args):
    from test_jams import player
    expected = identity()
    work = args.work
    deadline = time.monotonic() + args.timeout
    result = dict(expected, role="host", passed=False, phase="preparing")
    children = {}
    timing = HostDiagnostics()
    root = None
    try:
        with private_player_log(work):
            media, setup = make_fixture(work)
            root = work / "player"
            root.mkdir()
            result["phase"] = "hosting"
            with player(root, "host", JAM_NATIVE="1", JAM_WATCH="1", JAM_WATCH_PROBE="1", JAM_HOST_TIMING="1",
                        JAM_SOURCE_URL=str(media), JAM_SOURCE_SETUP=str(setup)):
                try:
                    def ready():
                        timing.record(read_json(root / "host-timing"))
                        return (root / "invite").exists()
                    wait_for(ready, "host manifest and native invite", deadline, 60)
                    handoff = dict(expected, role="handoff", invite=(root / "invite").read_text().strip(),
                                   expires_unix=int(time.time() + max(1, deadline - time.monotonic())))
                    validate(handoff, expected, "handoff")
                    atomic_json(args.handoff, handoff)
                    result["phase"] = "waiting-for-guest"
                    ready_at = None
                    ready_epoch = None
                    resume_at = None
                    seek_at = None
                    while time.monotonic() < deadline and not (work / "stop").exists():
                        snapshot = read_json(root / "host-timing") or {}
                        timing.record(snapshot)
                        now = time.monotonic()
                        if resume_at is None:
                            host_position = snapshot.get("source_seconds")
                            guest_position = snapshot.get("guest_min_seconds")
                            if (snapshot.get("ready_count") and not snapshot.get("held")
                                    and finite_number(host_position) and finite_number(guest_position)
                                    and abs(host_position - guest_position) <= 1.1):
                                if ready_at is None or ready_epoch != snapshot.get("epoch"):
                                    ready_at = now
                                    ready_epoch = snapshot.get("epoch")
                                if now - ready_at >= 2:
                                    (root / "pause").touch()
                                    resume_at = now + 12
                            else:
                                ready_at = None
                        elif seek_at is None and now >= resume_at:
                            (root / "resume").touch()
                            seek_at = now + 12
                        elif seek_at is not None and now >= seek_at:
                            atomic_json(root / "seek-to", 300)
                            seek_at = float("inf")
                        time.sleep(.2)
                    require((work / "stop").exists(), "Host lifetime expired")
                    require((root / "host-sees-guest").exists(), "The host never observed a guest")
                    require((root / "room-ui").exists(), "Host room controls did not initialize")
                    result.update(passed=True, phase="complete", guest_observed=True)
                finally:
                    timing.record(read_json(root / "host-timing"))
                    children = descendants()
    except Exception as error:
        result["error"] = str(error) if isinstance(error, ProbeFailure) else type(error).__name__
    finally:
        if root is not None:
            timing.record(read_json(root / "host-timing"))
        result["host_timing"] = timing.output
        result["cleanup"] = cleanup_verified(children)
        result["passed"] = result["passed"] and result["cleanup"]
        atomic_json(args.result, result)
    return 0 if result["passed"] else 1


def start_host(args):
    identity()
    args.work.mkdir(parents=True, exist_ok=False)
    environment = {key: value for key, value in os.environ.items() if key not in TOKEN_KEYS}
    with (args.work / "private-supervisor.log").open("wb") as stream:
        child = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "host",
            "--work", str(args.work), "--handoff", str(args.handoff), "--result", str(args.result),
            "--timeout", str(args.timeout)], env=environment, stdin=subprocess.DEVNULL,
            stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
    process = process_tree().get(child.pid)
    atomic_json(args.work / "supervisor.json", {"pid": child.pid, "started": process[1] if process else None})
    deadline = time.monotonic() + 145
    while time.monotonic() < deadline:
        if args.handoff.exists():
            print("Packaged Watch host ready; temporary handoff prepared.")
            return 0
        require(child.poll() is None, "Host failed before producing a handoff")
        time.sleep(.2)
    (args.work / "stop").touch()
    raise ProbeFailure("Host startup exceeded its deadline")


def stop_host(work):
    if not work.exists():
        return
    (work / "stop").touch()
    process = read_json(work / "supervisor.json") or {}
    pid, started = process.get("pid"), process.get("started")
    deadline = time.monotonic() + 15
    while isinstance(pid, int) and time.monotonic() < deadline:
        current = process_tree().get(pid)
        if not current or current[1] != started or current[2] == "Z":
            return
        time.sleep(.2)
    current = process_tree().get(pid) if isinstance(pid, int) else None
    if current and current[1] == started:
        # start-host created this dedicated session. Stop the owned session,
        # including a fixture encoder that may still be starting.
        if os.getpgid(pid) == pid:
            os.killpg(pid, signal.SIGTERM)
        else:
            os.kill(pid, signal.SIGTERM)


def finish_host(args):
    expected = identity()
    try:
        guest = receive_artifact(args.artifact, "guest-result.json", expected, "guest",
                                 time.monotonic() + args.timeout)
        require(guest.get("passed") is True and guest.get("cleanup") is True, "The guest network probe failed")
    finally:
        stop_host(args.work)
    host = validate(read_json(args.result), expected, "host")
    require(host.get("passed") is True and host.get("cleanup") is True, "The host network probe failed")
    print("Both runners passed packaged Watch over forced TCP; players and helpers stopped.")
    return 0


def run_guest(args):
    from test_jams import api, player
    expected = identity()
    args.work.mkdir(parents=True, exist_ok=True)
    deadline = time.monotonic() + args.timeout
    result = dict(expected, role="guest", passed=False, phase="receiving-handoff")
    children = {}
    try:
        handoff = (validate(read_json(args.handoff), expected, "handoff") if args.handoff
                   else receive_artifact(args.artifact, "handoff.json", expected, "handoff",
                                         min(deadline, time.monotonic() + 180)))
        with private_player_log(args.work):
            root = args.work / "player"
            result["phase"] = "joining"
            with player(root, "guest", JAM_NATIVE="1", JAM_INVITE=handoff["invite"],
                        JAM_WATCH_PROBE="1", JAM_SUBTITLE_PROBE="1", JAM_WATCH_STATE_PROBE="1"):
                try:
                    wait_for((root / "native-watch-player").exists, "native main player attachment", deadline, 70)
                    main_pid = (root / "native-watch-player").read_text().strip()
                    require(main_pid.isdigit(), "The native player marker has no process identity")
                    main_process = process_tree().get(int(main_pid))
                    require(main_process and main_process[2] != "Z", "The native main player is not running")
                    info = wait_for(lambda: read_json(root / "video-info-1-1"), "decoded guest video", deadline, 70)
                    wait_for((root / "decoded-1").exists, "advancing decoded video", deadline)
                    wait_for((root / "audio-1").exists, "decoded guest audio", deadline)
                    require(info.get("width", 0) > 0 and info.get("height", 0) > 0, "No decoded video dimensions")
                    url = (root / "guest-url").read_text().strip()
                    state = lambda: api(url + "/state")
                    probe = lambda: read_json(root / "subtitle-state-1") or {}
                    initial = state()
                    require(initial.get("interactive") is False and not initial.get("playback_controls"),
                            "The Watch host advertised guest controls")
                    wait_for(lambda: probe().get("pause") is False, "host-controlled playback", deadline)
                    wait_for(lambda: "Network primary" in probe().get("sub-text", "")
                             and "Network secondary" in probe().get("secondary-sub-text", ""),
                             "both decoded subtitle roles", deadline)
                    result.update(decoded_video=info, decoded_audio=True, dual_subtitles=True)
                    result["phase"] = "pause-resume"
                    epoch = initial["epoch"]

                    def saw_pause():
                        nonlocal epoch
                        current = state()
                        if current.get("status") in ("playing", "buffering"):
                            epoch = current["epoch"]
                        return current.get("status") == "paused" and probe().get("pause") is True

                    wait_for(saw_pause, "shared pause", deadline, 70)

                    def aligned_pause():
                        current, decoded = state(), probe()
                        clock = current.get("clock") or {}
                        position, start = decoded.get("time-pos"), decoded.get("demuxer-start-time")
                        if (current.get("status") != "paused" or decoded.get("pause") is not True
                                or decoded.get("seeking") or not finite_number(position) or not finite_number(start)
                                or "presentation_position" not in clock):
                            return None
                        source = position + start - clock["offset"] / 1000 + clock["source_start"] / 1000
                        if abs(source - clock["presentation_position"] / 1000) < .15:
                            return position, source

                    position, paused_source = wait_for(aligned_pause, "guest aligned to the shared paused frame", deadline)
                    time.sleep(.8)
                    _, held_source = wait_for(aligned_pause, "guest retained the shared paused frame", deadline, 3)
                    require(abs(held_source - paused_source) < .15, "Guest frame advanced while paused")
                    require(state()["epoch"] == epoch, "Pause restarted the stream")
                    wait_for(lambda: state().get("status") == "playing" and probe().get("pause") is False
                             and probe().get("time-pos", 0) > position + .5, "shared resume", deadline)
                    require(state()["epoch"] == epoch, "Resume restarted the stream")
                    result["pause_resume_retained_stream"] = True
                    result["phase"] = "source-seek"
                    # The runners do not share a monotonic clock. Measure the
                    # seek phases from the first new host epoch the guest sees.
                    started = None
                    loads = len(list(root.glob("video-info-1-*")))
                    seek_baseline = None
                    seek_phases = {}
                    rejected_observations = 0
                    seek_diagnostics = SeekDiagnostics(epoch)
                    result["source_seek"] = {"phase_seconds": seek_phases, "diagnostics": seek_diagnostics.output,
                                             "rejected_app_observations": rejected_observations}
                    def sought():
                        nonlocal seek_baseline, rejected_observations, started
                        decoded, observation = read_timed_probe(root / "subtitle-state-1")
                        captured = app_watch_observation(decoded, observation)
                        if captured is None:
                            rejected_observations += 1
                            result["source_seek"]["rejected_app_observations"] = rejected_observations
                            seek_baseline = None
                            return False
                        current, observation = captured
                        observed = observation["observed"]
                        new_epoch = current.get("epoch")
                        if started is None:
                            if not new_epoch or new_epoch == epoch:
                                return False
                            started = observed
                        sampled_seconds = round(observed - started, 3)
                        load_count = len(list(root.glob("video-info-1-*")))
                        loaded = load_count > loads
                        observation["loads"] = load_count
                        running = process_tree().get(int(main_pid))
                        require((root / "native-watch-player").read_text().strip() == main_pid
                                and running and running[1] == main_process[1] and running[2] != "Z",
                                "Source seek replaced or lost the native main player")
                        # These are first observed phases from existing polls,
                        # not extra requests or private endpoint diagnostics.
                        if new_epoch and new_epoch != epoch:
                            seek_phases.setdefault("host_epoch", sampled_seconds)
                            if loaded and decoded.get("path", "").endswith("/audio/" + str(new_epoch) + "/live.m3u8"):
                                seek_phases.setdefault("native_stream", sampled_seconds)
                        if not loaded:
                            seek_diagnostics.record(sampled_seconds, current, decoded, loaded,
                                                    seek_baseline, None, False, observation)
                            seek_baseline = None
                            return False
                        previous_baseline = seek_baseline
                        seek_baseline, progress = watch_seek_progress(current, decoded, epoch, seek_baseline,
                                                                     observation=observation)
                        seek_diagnostics.record(sampled_seconds, current, decoded, loaded,
                                                previous_baseline, seek_baseline, bool(progress), observation)
                        if seek_baseline is not None:
                            seek_phases.setdefault("shared_playback", round(observed - started, 3))
                        if not progress:
                            return False
                        seek_phases["advancing_playback"] = round(observed - started, 3)
                        return dict(progress, seconds=round(observed - started, 3),
                                    phase_seconds=seek_phases, diagnostics=seek_diagnostics.output,
                                    rejected_app_observations=rejected_observations)
                    result["source_seek"] = wait_for(sought, "sustained aligned playback at the requested source time", deadline, 70)
                    wait_for(lambda: "Network primary" in probe().get("sub-text", "")
                             and "Network secondary" in probe().get("secondary-sub-text", ""),
                             "both subtitle roles after source seek", deadline)
                    require(not list(root.glob("listener-*.log")), "Guest spawned a separate playback window")
                    require((root / "room-ui").exists(), "Normal guest controls did not initialize")
                    result.update(passed=True, phase="complete", main_player_only=True)
                finally:
                    children = descendants()
    except Exception as error:
        result["error"] = str(error) if isinstance(error, ProbeFailure) else type(error).__name__
    finally:
        result["cleanup"] = cleanup_verified(children)
        result["passed"] = result["passed"] and result["cleanup"]
        atomic_json(args.result, result)
    print("Guest network probe " + ("passed." if result["passed"] else "failed during " + result["phase"] + "."))
    return 0 if result["passed"] else 1


def self_test():
    expected = {"schema": 1, "run_id": "123", "run_attempt": "2", "source_revision": "a" * 40,
                "repository": "dnuow/kairo", "helper_sha256": "b" * 64, "scope": SCOPE}
    good = dict(expected, role="handoff", invite="KJ2-" + "c" * 80, expires_unix=1300)
    validate(good, expected, "handoff", now=1000)
    for patch in ({"run_id": "124"}, {"run_attempt": "1"}, {"source_revision": "d" * 40},
                  {"helper_sha256": "e" * 64}, {"expires_unix": 999}, {"expires_unix": 1601},
                  {"invite": "https://invalid.example/room"}, {"role": "guest"}):
        try:
            validate(dict(good, **patch), expected, "handoff", now=1000)
        except ProbeFailure:
            pass
        else:
            raise AssertionError("Invalid handoff accepted")
    for filename, accepted in (("handoff.json", True), ("../handoff.json", False)):
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr(filename, json.dumps(good))
        try:
            unpack_artifact(buffer.getvalue(), "handoff.json")
            assert accepted
        except ProbeFailure:
            assert not accepted
    def sample(seconds, movement=None, speed=1):
        movement = seconds * speed if movement is None else movement
        state = {"epoch": "2", "status": "playing", "track": {"duration": 600000}, "state_age_ms": 100,
                 "watch": {"speed": speed * 1000},
                 "clock": {"paused": False, "offset": 1000, "source_start": 300000,
                           "presentation_position": (300 + seconds * speed - .25) * 1000}}
        decoded = {"path": "http://127.0.0.1:1234/audio/2/live.m3u8", "pause": False,
                   "time-pos": 1 + movement, "demuxer-start-time": 0, "decoder-seek-count": 1,
                   "seeking": False, "paused-for-cache": False}
        observed = 100 + seconds
        observation = {"request_started": observed - .35, "response_ended": observed - .02,
                       "observed": observed, "probe_age": .05, "loads": 2}
        return state, decoded, observation

    state, decoded, observation = sample(0)
    passive = dict(decoded, **{"watch-observation": {
        "state": state, "request_seconds": .3, "receipt_age_seconds": .2,
        "request_sequence": 1, "predicted_target_seconds": 300,
    }})
    captured, timing = app_watch_observation(passive, observation)
    assert captured is state and captured["clock"] is state["clock"], \
        "The app observer must preserve the independent server clock without adjusting it"
    low, high = watch_alignment(captured, passive, timing)
    assert abs(low + .4) < 1e-6 and abs(high - .05) < 1e-6, \
        "The app timing adapter must conservatively include receipt, request and writer uncertainty"
    for lua_origin, python_origin in ((10, 9000000), (8000000, 20)):
        began, received, collected = lua_origin, lua_origin + .5, lua_origin + .75
        different = dict(passive, **{"watch-observation": dict(passive["watch-observation"],
            request_seconds=received-began, receipt_age_seconds=collected-received)})
        host, measured = app_watch_observation(different, dict(observation, observed=python_origin))
        bounds = watch_alignment(host, different, measured)
        assert abs(bounds[0] + .65) < 1e-6 and abs(bounds[1]) < 1e-6, \
            "Unrelated mpv and Python clock origins must not affect the host clock bounds"
    for changes in ({"request_seconds": -.1}, {"request_seconds": float("nan")},
                    {"receipt_age_seconds": -.1}, {"receipt_age_seconds": 1.8},
                    {"request_sequence": 0}, {"request_sequence": 1.5}):
        invalid = dict(passive, **{"watch-observation": dict(passive["watch-observation"], **changes)})
        assert app_watch_observation(invalid, observation) is None, \
            "Future, stale or invalid app timing must not become a fresh clock observation"
    for missing in ("request_seconds", "receipt_age_seconds", "request_sequence", "state"):
        invalid = dict(passive["watch-observation"])
        invalid.pop(missing)
        assert app_watch_observation(dict(passive, **{"watch-observation": invalid}), observation) is None
    assert app_watch_observation(decoded, observation) is None
    assert app_watch_observation(passive, dict(observation, probe_age=MAX_PROBE_AGE + .01)) is None
    assert app_watch_observation(passive, dict(observation, probe_age=-.01)) is None
    lagged_app = dict(passive, **{"time-pos": decoded["time-pos"] - 2.8})
    host, measured = app_watch_observation(lagged_app, observation)
    assert watch_seek_progress(host, lagged_app, "1", observation=measured) == (None, None), \
        "Observing the app must not allow a genuinely lagging decoded stream to pass"
    false_target = dict(passive, **{"watch-observation": dict(passive["watch-observation"],
        predicted_target_seconds=300, state=dict(state,
            clock=dict(state["clock"], presentation_position=305000)))})
    host, measured = app_watch_observation(false_target, observation)
    assert watch_seek_progress(host, false_target, "1", observation=measured) == (None, None), \
        "The client's predicted target must never replace the independent host clock in the gate"
    baseline, progress = watch_seek_progress(state, decoded, "1", observation=observation)
    assert baseline and progress is None, "A newly loaded frame must not prove playback progress"
    error_low, error_high = watch_alignment(state, decoded, observation)
    assert abs(error_low + .2) < 1e-6 and abs(error_high - .28) < 1e-6, \
        "Alignment must include state age, the whole request interval and local probe freshness"
    for invalid_state, invalid_decoded in (
            (dict(state, epoch="1"), decoded),
            (dict(state, status="paused"), decoded),
            (dict(state, clock=dict(state["clock"], paused=True)), decoded),
            (dict(state, clock={}), decoded),
            (state, dict(decoded, pause=True)),
            (state, dict(decoded, seeking=True)),
            (state, dict(decoded, **{"paused-for-cache": True})),
            (state, dict(decoded, path="http://127.0.0.1:1234/audio/1/live.m3u8")),
            (state, dict(decoded, **{"time-pos": float("nan")}))):
        assert watch_seek_progress(invalid_state, invalid_decoded, "1", baseline,
                                   observation=observation) == (None, None), \
            "A stale, paused or invalid snapshot retained seek progress"

    lagged_state, lagged, lagged_observation = sample(10)
    lagged["time-pos"] -= 2.8
    assert watch_seek_progress(lagged_state, lagged, "1", baseline,
                               observation=lagged_observation) == (None, None), \
        "The observed 2.8-second host/guest lag must fail even inside the requested source window"
    aged = dict(state, state_age_ms=1000, clock=dict(state["clock"], presentation_position=300000))
    assert watch_seek_progress(aged, decoded, "1", baseline, observation=observation) == (None, None), \
        "An old host clock must not appear aligned before state-age correction"
    for invalid_observation in (dict(observation, probe_age=MAX_PROBE_AGE + .01),
                                dict(observation, probe_age=-.01),
                                dict(observation, request_started=observation["observed"] - 3),
                                dict(observation, response_ended=observation["observed"] + .1), None):
        assert watch_seek_progress(state, decoded, "1", baseline,
                                   observation=invalid_observation) == (None, None), \
            "A stale or unbounded observation retained seek progress"
    with tempfile.TemporaryDirectory(prefix="kairo-probe-freshness-") as temporary:
        path = Path(temporary) / "snapshot.json"
        path.write_text(json.dumps(decoded), encoding="utf-8")
        actual, timing = read_timed_probe(path)
        assert actual == decoded and finite_number(timing["probe_age"])
        stale = time.time() - 1
        os.utime(path, (stale, stale))
        actual, timing = read_timed_probe(path)
        timing.update(request_started=timing["observed"] - .35,
                      response_ended=timing["observed"] - .02, loads=2)
        assert timing["probe_age"] > MAX_PROBE_AGE
        assert watch_seek_progress(state, actual, "1", baseline, observation=timing) == (None, None), \
            "An old local decoder file must not become a fresh observation when read again"
    burst_state, burst, burst_observation = sample(.6)
    assert watch_seek_progress(burst_state, burst, "1", baseline,
                               observation=burst_observation)[1] is None, \
        "A short decoded burst cannot prove five seconds of stable playback"

    for speed in (1, 1.5):
        window = None
        for index in range(11):
            current, frame, timing = sample(index / 2, speed=speed)
            window, progress = watch_seek_progress(current, frame, "1", window, observation=timing)
            assert window and (progress is not None) == (index == 10)
        assert progress["decoded_progress_seconds"] == 5 * speed
        assert progress["expected_progress_seconds"] == 5 * speed
        assert progress["progress_observation_seconds"] == 5 and progress["qualified_samples"] == 11
        assert progress["max_alignment_error_seconds"] <= MAX_ALIGNMENT_SECONDS

    window = None
    for index in range(11):
        current, frame, timing = sample(index / 2, movement=.89 * index / 2)
        window, progress = watch_seek_progress(current, frame, "1", window, observation=timing)
        assert progress is None, "Less than 90% of expected decoded advancement passed"
    assert window.started == 105, "Slow playback must begin a fresh observation window"
    window = None
    for index in range(11):
        current, frame, timing = sample(index / 2)
        frame["decoder-seek-count"] = 1 if index < 5 else 2
        window, progress = watch_seek_progress(current, frame, "1", window, observation=timing)
        assert progress is None, "A correction seek must discard earlier decoded progress"
    assert window.started == 102.5
    gap_state, gap_frame, gap_observation = sample(2)
    gap, progress = watch_seek_progress(gap_state, gap_frame, "1", baseline, observation=gap_observation)
    assert gap.started == 102 and progress is None, "An unsampled gap must not count as uninterrupted playback"
    new_path = dict(decoded, path="http://127.0.0.1:1235/audio/2/live.m3u8")
    changed, progress = watch_seek_progress(state, new_path, "1", baseline, observation=observation)
    assert changed != baseline and progress is None, "A replacement path reused prior decoder progress"
    assert watch_seek_progress(state, dict(decoded, **{"time-pos": 40}), "1", baseline,
                               observation=observation) == (None, None), \
        "Playback outside the requested source window passed"
    trace = SeekDiagnostics("1")
    state["clock"]["presentation_position"] = 300500
    state["quality"] = {"mode": "Auto", "profile": "high", "reason": "initial"}
    trace.record(0, state, decoded, True, None, baseline, False, observation)
    trace.record(.2, state, decoded, True, baseline, baseline, False, observation)
    count = len(trace.output["samples"])
    trace.record(.4, state, decoded, True, baseline, baseline, False, observation)
    assert len(trace.output["samples"]) == count, "Unchanged states were sampled more often than once a second"
    trace.record(1.3, state, decoded, True, baseline, baseline, False, observation)
    assert len(trace.output["samples"]) == count + 1
    paused = dict(state, clock=dict(state["clock"], paused=True))
    trace.record(1.4, paused, decoded, True, baseline, None, False, observation)
    last = trace.output["samples"][-1]
    assert last["progress_state"] == "shared_clock_not_playing" and last["baseline_reset"]
    assert last["source_seconds"] == 300 and last["presentation_seconds"] == 300.5
    assert last["source_minus_presentation"] == -.5 and last["epoch_changes"] == 1
    assert (last["quality_mode"], last["quality_profile"]) == ("Auto", "high")
    for index in range(500):
        sample = dict(decoded, seeking=bool(index % 2), **{
            "decoder-seek-count": index, "demuxer-cache-duration": index / 50, "paused-for-cache": False})
        trace.record(2 + index / 10, state, sample, True, baseline, baseline, False, observation)
    assert 0 < len(trace.output["samples"]) <= MAX_SEEK_SAMPLES and trace.output["dropped"] > 0
    assert trace.output["samples"][-1]["decoder_seek_count"] == 499
    assert len(json.dumps(trace.output).encode("utf-8")) <= MAX_SEEK_DIAGNOSTICS
    result = dict(expected, role="guest", passed=True, cleanup=True,
                  source_seek={"phase_seconds": {"host_epoch": 1.2}, "diagnostics": trace.output})
    assert len((json.dumps(result, sort_keys=True) + "\n").encode("utf-8")) < MAX_JSON
    private = "private-source-token"
    sensitive = dict(state, epoch=private, status=private, title=private, invite=private,
                     quality={"mode": private, "profile": private, "reason": private})
    unsafe = dict(decoded, path="https://example.invalid/" + private + "/audio/" + private + "/live.m3u8",
                  **{"time-pos": float("nan"), "demuxer-cache-duration": float("inf"), "sub-text": private})
    safe = SeekDiagnostics("1")
    safe.record(0, sensitive, unsafe, True, None, None, False)
    encoded = json.dumps(safe.output, allow_nan=False)
    assert private not in encoded and "://" not in encoded and '"path"' not in encoded
    assert safe.output["samples"][0]["quality_mode"] is None
    assert safe.output["samples"][0]["cache_seconds"] is None
    host = HostDiagnostics()
    host_state = dict(seconds=1, epoch=7, source_seconds=10, speed=1, physical_pause=False,
                      requested_pause=False, held=False, guests=1, feedback_count=1, ready_count=1,
                      guest_min_seconds=10, guest_max_seconds=10, guest_buffer_seconds=1.2, guest_starved=False,
                      encoder_starts=1, encoder_job=True, encoder_frozen=False, encoder_finished=False,
                      upload_job=False, produced_end_seconds=None, published_end_seconds=None,
                      encoder_started_seconds=.8, encoder_start_epoch=7)
    host.record(host_state)
    host.record(dict(host_state, seconds=1.3, produced_end_seconds=11))
    host.record(dict(host_state, seconds=1.6, produced_end_seconds=11, published_end_seconds=11))
    assert host.output["encoder_runs"][0]["first_production_gap_seconds"] == .5
    assert host.output["encoder_runs"][0]["first_publication_gap_seconds"] == .8
    assert host.output["encoder_runs"][0]["resume"] is False
    count = len(host.output["samples"])
    host.record(dict(host_state, seconds=1.7, produced_end_seconds=11, published_end_seconds=11))
    assert len(host.output["samples"]) == count, "Steady host states were sampled more often than once a second"
    host.record(dict(host_state, seconds=1.8, held=True, physical_pause=True))
    assert len(host.output["samples"]) == count + 1, "A host hold transition was not retained"
    resumed = dict(host_state, seconds=3, encoder_starts=2, encoder_started_seconds=2.8,
                   start_produced_end_seconds=11, start_published_end_seconds=11,
                   produced_end_seconds=11, published_end_seconds=11)
    host.record(resumed)
    host.record(dict(resumed, seconds=3.5, produced_end_seconds=12))
    host.record(dict(resumed, seconds=4, produced_end_seconds=12, published_end_seconds=12))
    run = host.output["encoder_runs"][-1]
    assert run["resume"] and run["first_production_gap_seconds"] == .7
    assert run["first_publication_gap_seconds"] == 1.2, "Resume publication was measured from another clock"
    for index in range(700):
        generation = index // 20 + 3
        host.record(dict(host_state, seconds=5 + index / 10, encoder_starts=generation,
                         encoder_started_seconds=5 + index // 20 * 2,
                         held=bool(index % 2), source_seconds=20 + index / 10,
                         produced_end_seconds=21 + index / 10, published_end_seconds=20.5 + index / 10))
    assert 0 < len(host.output["samples"]) <= MAX_HOST_SAMPLES and host.output["sample_drops"] > 0
    assert 0 < len(host.output["encoder_runs"]) <= 12 and host.output["encoder_run_drops"] > 0
    assert len(json.dumps(host.output, allow_nan=False).encode("utf-8")) <= MAX_HOST_DIAGNOSTICS
    result = dict(expected, role="host", passed=True, cleanup=True, host_timing=host.output)
    assert len((json.dumps(result, sort_keys=True) + "\n").encode("utf-8")) < MAX_JSON
    sanitized_host = HostDiagnostics()
    sanitized_host.record(dict(host_state, epoch=private, source_seconds=float("inf"),
                               requested_pause=private, held=private, encoder_started_seconds=private,
                               start_published_end_seconds=private, path="https://example.invalid/" + private,
                               invite=private, args=[private]))
    sanitized = json.dumps(sanitized_host.output, allow_nan=False)
    assert private not in sanitized and "://" not in sanitized and '"path"' not in sanitized
    row = dict(zip(sanitized_host.fields, sanitized_host.output["samples"][0]))
    assert row["source_seconds"] is None and row["requested_pause"] is None and row["held"] is None
    assert all(type(value) in (int, float, bool, type(None)) for value in row.values())
    print("Network handoff, sustained aligned seek playback, bounded host/guest timing and field-safety checks passed.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("self-test", "start-host", "host", "finish-host", "stop-host", "guest"))
    parser.add_argument("--work", type=Path)
    parser.add_argument("--handoff", type=Path)
    parser.add_argument("--result", type=Path)
    parser.add_argument("--artifact")
    parser.add_argument("--timeout", type=int, default=420)
    args = parser.parse_args()
    os.umask(0o077)
    require(30 <= args.timeout <= 480, "Probe timeout must be 30–480 seconds")
    if args.command == "self-test":
        return self_test()
    require(args.work is not None, "A disposable work directory is required")
    if args.command == "stop-host":
        stop_host(args.work)
        return 0
    require(args.result is not None, "A result path is required")
    if args.command in ("start-host", "host"):
        require(args.handoff is not None, "A handoff path is required")
    return {"start-host": start_host, "host": run_host, "finish-host": finish_host, "guest": run_guest}[args.command](args)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ProbeFailure as error:
        print("Watch network probe: " + str(error), file=sys.stderr)
        raise SystemExit(1) from None

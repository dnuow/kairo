# KAIRO 0.6.10: changes, cost, and verification

This maintenance update starts from the shipped, balanced 0.6.9 source at
`a14c36de0d28055fe1d0705a040d41dcb1f45b71`. It is a new version, 0.6.10, so the
normal updater can distinguish it from an installation already running 0.6.9.
The published 0.6.9 tag is not moved.

The GitHub handoff contains a complete source snapshot and a binary Git patch
against that base. The patch records every source, documentation, image, and
binary change, including removal of the old module directory. The PC update
contains application code and a manual updater for an existing installation.
Neither archive is a newly built Full, Lite, or UI Only setup executable.

## Application directory and updates

The active application moves from `kairo-modules/r6.5-system/` to
`kairo-modules/system/`. All 69 modules retain their original load order. Lazy
help tables and native tray/sound helper lookups use the new path. Separate
historical icon and sound asset-bank directories are not renamed: they contain
different assets and are still referenced by the interface.

The in-app patch has a deliberate exception. The old 0.6.9 updater accepts only
the old directory name and would discard a sibling `system` directory. The
release builder therefore puts the new code in a single legacy-named transport
container with an explicit version marker. The new loader validates that
marked payload and moves it to `system` before loading it. It checks the module
inventory, lazy data, native helpers, updater helpers, version, and Lua syntax.
An unmarked old tree is never silently used as the new application. A complete
same/newer canonical tree wins over a superseded compatibility container.

The new update helpers validate and stage the payload, keep the replaced
application in a backup, and restore it when a reported move error interrupts
installation. They reject incomplete or malformed payloads, archive traversal,
links, duplicate paths, and conflicting update locks. The manual Windows
wrapper requires mpv to be closed and supports a custom configuration path.
The default is `%APPDATA%\mpv`; it does not guess a portable directory.

The user's configuration, library/history, saved playlists, bookmarks,
favorites, media, fonts, icon banks, and caches stay in place. Runtime paths
are retained; the Windows helper changes only the runtime manifest's version
field. Backups are retained for manual recovery and are not automatically
pruned. The first installation through an old 0.6.9 client still executes that
client's old extraction code; new safeguards cannot protect it retroactively.
Abrupt termination or power loss can require manual recovery from the backup.

## Discord artwork: the existing Litterbox integration

The uploader was already present. This update repairs and exposes its actual
control path; it does not add another hosting service.

| Change | Result |
| --- | --- |
| Use `runtime.ffmpeg` from `kairo-runtime.json` | The encoder uses the same configured executable as local previews, including a path containing spaces. Previously it tried a nonexistent helper and otherwise relied on PATH. A working local cover therefore did not guarantee a working Discord JPEG encode. |
| Visible music and video policies: `Follow RPC` / `Off` | Both default to Follow RPC, as requested: music-cover and video-thumbnail uploads work when RPC and the corresponding activity are enabled. RPC itself still defaults off. Each explicit Off choice persists. |
| Supersede the old boolean preferences | Their saved `no` could reflect old defaults; they no longer silently defeat the new visible policies. This is an intentional preference migration. |
| Keep upload choices local when importing preferences | A preferences import does not replace either locally chosen upload policy, following the existing exclusion for other integration enable/upload switches. |
| Keep the displayed artwork | Music uses KAIRO's existing cover cache; video uses a preview image. Pending local artwork uses the neutral KAIRO icon rather than briefly showing an unrelated catalog image. Public lookup retains its separate switch and fallback role. |
| Reuse identical image content | A SHA-256 digest of the actual cached pixels, media kind, and dimensions identifies matching images across track paths. Reuse preserves the original uploaded URL and expiry. Album/artist text alone never merges different covers. |
| Visible artwork status | Preparation, encoding failure, uploading, upload failure, uploaded artwork, public fallback, waiting, and disabled conditions are distinguishable. |
| Track the current subprocess | Cancellation follows work from FFmpeg to curl. The previous code could retain the already-completed encoder handle instead of the active upload. |
| Guard completion against stale playback | Results must still match the current job generation, media path, media kind, and thumbnail key. A callback from an old track cannot publish that track's cover for the new one. |
| Preserve a specifically tagged Discord thumbnail job | An unrelated visible page no longer prunes it repeatedly. RPC-off, the relevant activity-off, upload-Off, track changes, and shutdown still cancel it. Ordinary UI thumbnail pruning is unchanged. |
| Refresh presence after success | An accepted uploaded URL invalidates the previous activity signature so the current Discord activity receives the artwork. |
| Validate public candidates | An invalid early metadata URL no longer masks a valid later field. MusicBrainz identifiers and YouTube hosts are checked, and Apple candidates must match the relevant artist/album/title metadata. |

Music covers reuse the same 320 by 320 BGRA cache as the music page. Video
activity uses a thumbnail of the current local video. The upload contains a
small JPEG and requests a **24-hour** Litterbox lifetime. The audio/video file
and original media filename are not sent by this upload. The old help's
72-hour claim is corrected to match the existing `time=24h` request. Turning
uploads off cancels pending work; it cannot revoke an image already received
by Litterbox.

An upload starts only for eligible current local playback with an accepted
Discord activity. Uploaded-content records and thumbnail-path aliases are
each bounded to 256 entries. They retain small keys, URLs, and timing metadata,
not a collection of raw images. URL reuse keeps the original 24-hour expiry
and 60-second renewal margin; it does not extend Litterbox's lifetime. These
are in-memory caches for the current player session, not persistent storage
across application restarts.

The existing FFmpeg process calculates the image digest while encoding the
JPEG. A new track may still require that small encode to establish its image
identity, but a matching result avoids another upload, including during the
HTTP cooldown. Failed attempts back off for five minutes; HTTP starts are at
least 15 seconds apart. A different image waiting for that allowance retains
one prepared JPEG and resumes through the existing RPC tick, without an
encoding loop or another timer. Public positive and negative results remain
bounded to 256 entries, with a ten-minute retry after an unsuccessful lookup.
At most one upload job and one public lookup job are active. Apple requests
inspect up to five candidates in the existing album, then song sequence; no
country-search expansion was added.

## Timeline previews and local playback buffering

The existing design is retained: one background keyframe-only pass builds a
temporary sheet, hovering reads prepared images immediately, and the sheet is
deleted when the video ends. End-of-video deletion is not a new feature.

The original FPS filter dropped the final keyframe of an 18-second test clip
with keyframes at 0 and 10 seconds. It produced one image, and the lookup then
clamped every later timestamp to that image. The filter now preserves the
final sample at EOF. Lookup returns only an available frame for the requested
bucket, showing Loading while that frame is pending and No preview after a
short or failed result. There are no hover-triggered decoder jobs.

An early hover could also start extraction before the delayed file-loaded
hook restarted it. Starts are now idempotent for the current media/key. Each
pass owns filenames containing its player PID and serial, so cancelled
callbacks and independent instances cannot delete a newer pass's files.
Turning Timeline previews or Thumbnails off immediately aborts the process
and removes its files. Re-enabling or changing the interval starts one
eligible pass; a failed process does not respawn on every hover.

Generation selects a normal video stream rather than an attached cover and
has an explicit 240-frame / 30 MiB output bound. Full includes the required
FFmpeg executable. Lite/UI Only can provide FFmpeg through runtime
configuration or PATH. If it is missing or fails, the timeline shows No
preview. The existing music/library thumbnail engine and its bundled-mpv
fallback are unchanged. An alternative mpv sheet pass was tested but omitted
because it still lost the second keyframe in the sparse fixture.

The reported local Buffering message stopped when previews were disabled and
the file reopened. The original pass can compete for disk access: on a 276 MB,
634.6-second demonstration file, it read essentially the entire file despite
decoding only 143 keyframes. It finished in 3.54 seconds, using 3.80 CPU-seconds
and 70.7 MiB peak subprocess RSS on this host. These original-pass measurements
do not establish the user's Windows performance or a total-memory bound.

Preview generation now uses the original unrestricted input scan and two decoder threads, with no artificial read-rate or media-time cap. Existing frame selection, cancellation, bounded output and cleanup fixes remain. Cached previews are immediate. The earlier local buffering may return; no native Windows performance test was performed.

The off/on recovery, including subsequent videos, does not alone identify
which transient state affected that installation. The update addresses the
reproduced EOF, availability, start, and ownership defects and the confirmed
background-work tradeoff. It does not claim every cause of buffering is fixed.

## Language and interface changes

The Windows tray receives localized Restore, Play/Pause, Previous, Next, and
Exit labels through its existing launch arguments. UTF-8 is converted to
UTF-16 for the native menu. English, Japanese, English/Japanese,
Japanese/English, and Portuguese are supported, with the selected bilingual
order. Legacy tray arguments, custom icons, and restore signaling remain
supported.

New and restored Discord labels, values, statuses, and help are covered by the
same five language modes. A settings footer was also being translated twice:
its numeric slash was mistaken for a bilingual separator in Japanese mode.
The already-localized footer is now rendered as plain text so the page number
is retained. This is a single-call rendering fix, not a change to text fitting
or the layout engine.

The existing 0.6.9 corrections remain: Japanese shortcut explanations keyed by
action ID, saved-playlist wording, Portuguese help/search behavior, and Windows
portable-playlist path handling. They are retained fixes, not newly discovered
0.6.10 changes.

## Installers, release tools, and documentation

Windows Inno Setup reads the staged `VERSION`, preserves existing playback
configuration by default, and supports Full, Lite, and UI Only staging. It no
longer relies on a broad pre-delete or silently terminates the running player.
The historical C# installer sources are labeled unsupported; they were not
rebuilt or presented as current installers.

The Linux installer reads `VERSION`, stages application updates through the
new helper, preserves existing configuration bytes, and writes alternative
distributed defaults with a `.kairo-default` suffix. It accepts a custom
configuration directory, writes a correct runtime version, and uses a
configuration-aware desktop launcher. Uninstall is scoped to KAIRO's owned
files and preserves unrelated modules, user data, and update backups.

The release builder creates deterministic ZIP/tar archives, a reviewable
binary Git patch, manifests, and a source/build record. The verifier checks
the actual archives and applies the patch to an isolated copy of the base,
then compares every source file. New Python-bytecode/build ignores supplement
the existing exclusions for personal state and caches.

The README now documents installation variants, prerequisites, migration,
Discord behavior, and performance limits. It correctly describes 33 font
files across four families. Six genuine application screenshots replace the
old set, including licensed Big Buck Bunny playback with the top bar and
bottom dock visible. Credits, source hashes, capture settings, and a reusable
isolated capture harness are included. The demonstration movie itself and
the user's private screenshots or media are not included.

## Exact source areas

Paths below are relative to the source root. Apart from the rename, files
without a content change retain the shipped version. The binary Git patch is
the complete, line-by-line record.

| Files or area | Content change |
| --- | --- |
| `VERSION`; `system/core/bootstrap.lua` under `kairo-modules/` | Set application version to 0.6.10. |
| `scripts/kairo.lua` | Canonical module root and marked old-client migration/validation. |
| `kairo-modules/system/settings/descriptions.lua` | Update lazy-data paths. |
| `kairo-modules/system/media/preview.lua`; `pages/playback.lua` | Update the sound-helper path and repair the single timeline sheet: EOF frames, ownership, cancellation, and frame selection. |
| `kairo-modules/system/system/updater.lua`; `assets/apply-update.ps1`; `assets/apply-update.sh` | Invoke staged helpers and install the canonical tree with backups. |
| `installer/Update-KAIRO.ps1`; `installer/Update-KAIRO.cmd` | Manual Windows update entry points. |
| `kairo-modules/system/system/tray.lua`; `assets/tray.c`; `assets/tray_labels.h`; `assets/kairo-tray.exe`; `assets/kairo-tray.build.json` | Localized native tray labels and reproducible rebuilt helper. |
| `kairo-modules/system/core/preferences.lua`; `core/transfer.lua`; `settings/features.lua`; `settings/schema.lua` | Visible music/video policies, import handling, controls/status, change notifications, and timeline-setting cancellation/restart. |
| `kairo-modules/system/media/integrations.lua`; `media/preview_cache.lua` | Existing public/local artwork pipeline fixes, identical-image URL reuse, HTTP pacing, and the tagged-thumbnail exception. |
| `kairo-modules/system/locales/strings.lua`; `locales/pt.lua`; `locales/pt_help.lua`; `settings/descriptions_data.lua` | Discord labels/statuses/help, corrected upload lifetime, and concise timeline dependency/preparation help. |
| `kairo-modules/system/pages/settings.lua` | Prevent double translation of the numeric footer. |
| `installer/KairoSetup.iss`; `install-linux.sh`; `uninstall-linux.sh` | Version/path/configuration handling and scoped installation/removal. |
| `installer/KairoSetup.cs`; `UninstallKairo.cs` | Historical-source notices only. |
| `tools/`; `tests/`; `.gitignore` | Build/verification tools, focused regressions, and development-file ignores. |
| `README.md`; `docs/` | Release instructions, complete change/validation record, and genuine screenshots. |

In rows that begin with a full `kairo-modules/system/` path, subsequent short
paths in that row share that root. Installer rows similarly share
`installer/` where the path is abbreviated.

## Hardware and storage implications

The balanced 0.6.9 renderer, text-fitting caches, dropdown-width caches, and
general scheduler are preserved. This update does not change shader defaults,
hardware decoding, visualizer quality, or UI refresh rate. No new recurring
timer or background service is introduced. The tray keeps its existing
250 ms Lua mailbox interval and 500 ms native watchdog interval.

Enabled, uncached Discord artwork can add existing thumbnail extraction,
a single-thread JPEG encode, and an image upload. A cached thumbnail path
avoids repeating that work on every RPC tick. A new path with identical pixels
still encodes once to establish identity, then reuses the uploaded URL. The
native SHA-256 output uses that same encoder process, with no synchronous Lua
loop over the image bytes and no extra worker. A prepared upload waiting for
the HTTP cooldown keeps one small temporary JPEG.

The metadata/URL caches are bounded; raw image collections are not retained
for deduplication. Inspecting up to five Apple candidates adds bounded parsing
work. Enabled uploads have real CPU, I/O, and network costs; matching artwork
avoids redundant HTTP transfers. None of this is a measured improvement in
overall application CPU or RAM usage.

The native tray executable is 6,144 bytes rather than 12,288 bytes after the
reproducible rebuild. That is a file-size result; it is not evidence of lower
running CPU or memory use. The compatibility migration validates and moves
files at first startup after a marked patch; ordinary starts only check for
its marker. A locked superseded container may require a later retry.

Documentation screenshots and capture tools are not loaded by the player.
Update backups use disk space and remain until the user removes them after
checking the installation. Existing mpv, FFmpeg, other runtimes, fonts, shaders,
and icon banks are reused by the PC update, rather than copied into it.

## Verification scope

The following focused suites passed on the Lua 5.4 command-line runtime,
Lua 5.2, and LuaJIT 2.1. Each runtime used a fresh test environment.

| Suite | Result per runtime |
| --- | --- |
| Locales, help, shortcut explanations, and settings search | 1,021 assertions passed |
| Saved playlists | 34 assertions passed |
| Tray localization, arguments, and lifecycle | 80 assertions passed |
| Discord artwork, policy/import behavior, cancellation, and caches | 169 assertions passed |
| Updater invocation for Linux and the three Windows variants | 61 assertions passed |
| Settings footer through the real renderer/localization path | 20 language/page/scroll scenarios passed |
| Timeline sheet generation, lookup, cancellation, and pacing | 91 assertions passed in the earlier paced build (historical) |

That is **1,456 assertions plus 20 rendered-footer scenarios per runtime**.
All 72 application Lua files decoded as UTF-8 and compiled under Lua 5.2 and
LuaJIT. The loader retained 69 unique modules in the shipped order, every
required file was nonempty, and both version fields reported 0.6.10. The final
focused run hashed 88 application/helper/version/test files and confirmed they
did not change while its checks ran.

The migration suite passed **24 test methods**, performing real temporary
filesystem installations and exercising both Bash and PowerShell helpers.
It executes the unchanged 0.6.9 patch application functions before the new
loader migration. It covers malformed or incomplete input, locked updates,
the closed-player guard, and injected failure at each commit move: five moves
for Bash and seven for PowerShell. Blocked rollback retains recovery files.
Linux installation, runtime version, custom path handling, configuration
preservation, and scoped uninstall were exercised as part of that suite.

The actual application JPEG encoder command ran through a configured FFmpeg
path containing spaces. Using a KAIRO-logo BGRA fixture, it produced a valid
320 by 320 JPEG of 8,151 bytes. A dual-output probe produced the same JPEG and
a SHA-256 digest matching the exact 409,600-byte BGRA input in that one process.
The subsequent curl upload command was captured and discarded. **No user
image, audio, or video file was uploaded during these checks.** Artwork
callback tests simulate remote responses and Discord state.

The native tray helper was built twice with Zig 0.13.0; both 6,144-byte files
and their manifests matched. C tests covered UTF-16 labels and legacy
arguments, and PE/import checks confirmed the intended Windows binary form.

Visual review covered the six final README images and **35 final focused
Integrations views**: two real scroll positions, both upload-policy dropdowns,
and the music-cover, video-thumbnail, and artwork-status help panels in each
of the five language modes. The labels, values, status, and full help fit at
1280 by 720, 100% interface/text scale. Bilingual order and the actual
Off / Follow RPC selection mapping were checked. All five updated timeline
help panels were also inspected. Discord was disabled in the isolated capture
configuration, so these images do not simulate a successful online upload.

Before delivery, the packaging gate checks all archive CRCs and manifest
hashes, exact PC/source/compatibility-patch payload equality, and clean
application of the included binary Git patch against the recorded base. A
separate smoke check executes the extracted PC wrapper against a temporary
custom configuration, verifies installed file hashes and preserved user-file
markers, and checks backups, runtime version, and lock/stage cleanup.

### Limits that remain

The actual emitted preview command ran the 18-second fixture in 2.261 seconds
at the original derived 8x rate (before the speed correction), producing the same two images as an unpaced reference.
A separate 0.5x run took 34.804 seconds with byte-identical output. Native
application captures verified changing offsets and correct images, one
background job, fresh-file transitions, and cleanup. The original one-frame
result was reproduced before applying the fix. This host did not reproduce
the reported local buffering; the restored unrestricted scan needs confirmation on the affected
Windows installation. No new recurring timer or per-hover process is used.

The PowerShell runs used **PowerShell 7.4.13 on Linux**. Windows PowerShell 5.1,
native Windows sharing/rename behavior, the native tray's desktop display,
Inno Setup compilation and installation, live Discord IPC, and actual
Litterbox service delivery were not executed here. Full, Lite, and UI Only
installer definitions are included, but new setup EXEs were not built.

The observed FFmpeg-path bug is sufficient to explain a local cover working
while a Discord JPEG encode fails; this review does not prove that it was the
only cause on the user's particular PC. After applying the update, the visible
artwork-status row provides the next concrete diagnostic if Discord still
uses the fallback icon.

This is not a fresh exhaustive audit of every menu at every window size,
font, DPI, and text scale, nor a CPU/GPU/RAM benchmark or a test of every older
release. Bounded title fields can still truncate long media metadata. The
focused result establishes the changes and tested cases described above;
broader claims would require broader execution.


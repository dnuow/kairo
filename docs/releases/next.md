# Next desktop update

## Ready for testing

- **Random sort order & anytime reshuffle:** Choose **Random** in the Library sort menu to shuffle albums and media grids, keep the order while inspecting an album, and reshuffle anytime via the shuffle button or by re-selecting **Random**.
- **Large-library & UI performance overhaul:** Fixed `trim_memory()` accidentally loading `kairo-library.json` during playback, added atomic `ReplaceFileW` backup rotation, O(1) album/progress lookups, sliced missing-file cleanup and Auto DJ tag checks, fast CJK reading lookup tables, ~30× faster `X.ui_text`, cached deck lists and position-independent Library card templates, stable GPU icon slots, and multi-rect Direct2D bevels + cached `IDWriteTextFormat` in `kairo_canvas.h`.
- **Stability & bug fixes:** Tag Editor scroll/focus/cleanup fixes, scrollbar short-pane safety, Saved Playlists & History 2D grid navigation, `MBTN_BACK` fix, modal input isolation, multi-window volume/migration reconciliation, Windows tray & Linux updater hardening, Watch Together HLS format leak & transport fixes, Sleep Timer Repeat-All & live status fixes, secondary subtitle fixes, Discord RPC fixes, Soulseek/Media Server/Recorder fixes, and Media Proxy/Transfer helper fixes.

X.descriptions = {
    ["Preview size"]="Change the displayed size of library cards and cover flow. Larger sizes show fewer items per page; List and Details stay compact.",
    ["Video profiles"]="Choose a coordinated video processing preset. Profiles can change scaling, debanding and shaders; demanding presets may increase GPU load.",
    ["Shader manager"]="Enable or disable available GLSL shaders. Multiple shaders can increase GPU cost and change image detail.",
    ["Hardware decoding"]="Select how compressed video is decoded. Auto-safe prefers supported hardware paths; Off uses the CPU. Compatibility varies by codec and device.",
    ["Upscaling"]="Choose the filter for enlarging video. Higher-quality filters can preserve detail better but may require more GPU time.",
    ["Downscaling"]="Choose the filter for reducing video resolution. Filters differ in sharpness, ringing and aliasing.",
    ["Chroma scaling"]="Choose how lower-resolution color samples are reconstructed. More complex filters may improve colored edges at additional GPU cost.",
    ["Debanding"]="Reduce visible steps in smooth gradients. May soften fine detail and increase GPU work.",
    ["Video sync"]="Choose audio-clock synchronization or display-resample synchronization. Display resampling adjusts playback timing to the display refresh rate.",
    ["Interpolation"]="Blend frames at display refresh intervals to reduce judder when supported by the video sync mode. Can add GPU cost and motion artifacts.",
    ["Deinterlace"]="Reconstruct progressive frames from interlaced material. Leave off for ordinary progressive video unless needed.",
    ["Brightness"]="Adjust picture brightness relative to the neutral value of zero. Does not change monitor backlight brightness.",
    ["Contrast"]="Adjust the difference between light and dark areas. Excessive values may clip detail.",
    ["Saturation"]="Adjust color intensity. Zero is neutral; negative values reduce color intensity.",
    ["Gamma"]="Adjust the tonal response of the picture, particularly midtones. Zero is neutral.",
    ["Aspect ratio"]="Override the displayed aspect ratio or preserve the source ratio. An incorrect override can distort the picture.",
    ["Zoom"]="Magnify or shrink the picture around its center. Zero is the original scale; positive values can crop the edges.",
    ["Volume normalization"]="Choose no normalization, ReplayGain track or album tags, or dynamic processing. Tag-based modes require suitable metadata.",
    ["Ten-band equalizer"]="Open the equalizer to adjust frequency-band gains, choose presets and control headroom.",
    ["Volume"]="Change playback output volume. This is separate from the Windows system volume.",
    ["Mute"]="Silence audio without changing the stored volume level.",
    ["Pitch correction"]="Preserve audio pitch when changing playback speed. Disabling it makes pitch vary with speed.",
    ["Channels"]="Choose the requested audio channel layout. Match the connected speakers or receiver to avoid unsuitable mixing.",
    ["Audio delay (s)"]="Shift audio relative to video, in seconds, to compensate for synchronization problems.",
    ["Audio tracks"]="Open the track list to select an available audio stream or disable audio.",
    ["Audio device"]="Choose the audio output device available to mpv.",
    ["Visible"]="Show or hide the selected subtitle track without changing track selection.",
    ["Font"]="Choose the font for subtitles rendered with configurable styling. ASS subtitles may retain their own fonts.",
    ["Font size"]="Adjust the base subtitle font size. Styled ASS subtitles may retain their embedded size.",
    ["Subtitle scale"]="Scale subtitle text relative to its usual size. Effects depend on the subtitle format and override mode.",
    ["Outline"]="Change subtitle outline thickness to improve readability over bright backgrounds.",
    ["Shadow"]="Change the subtitle shadow offset. Zero disables the offset.",
    ["Position (%)"]="Set the vertical subtitle position; higher values place subtitles closer to the bottom.",
    ["Bottom margin"]="Set the lower margin for subtitles that use mpv styling.",
    ["Subtitle delay (s)"]="Shift subtitles relative to playback, in seconds, to correct timing mismatches.",
    ["ASS style override"]="Choose how much embedded ASS styling mpv overrides. Original styles may be important for signs and typesetting.",
    ["Language preference"]="Set the preferred order for automatic subtitle track selection. This does not change the KAIRO interface language.",
    ["External subtitle autoload"]="Choose how mpv finds adjacent subtitle files: none, exact filename, fuzzy match or all supported files.",
    ["Subtitle tracks"]="Open the subtitle menu to select internal or external tracks and access secondary subtitles.",
    ["Load subtitle file"]="Open a subtitle file from disk and add it to the current media.",
    ["Speed"]="Change playback speed. Higher speeds may require more decoding work; pitch correction is controlled separately.",
    ["Loop file"]="Repeat the current media indefinitely or play it once.",
    ["Loop playlist"]="Repeat the current queue indefinitely or stop at its end.",
    ["Keep open"]="Control whether mpv keeps the playback window or final frame open after media finishes.",
    ["Save position"]="Enable mpv's saved playback position when quitting with supported save-position behavior.",
    ["Resume from history"]="Use KAIRO's recorded playback position when reopening a recent item.",
    ["Seek step (s)"]="Set the number of seconds moved by ordinary seek shortcuts and transport buttons.",
    ["Volume step"]="Set the amount of volume change per normal keyboard or wheel adjustment.",
    ["Close media destination"]="Choose where the interface returns after closing media: previous context, Home or Library.",
    ["Queue on close media"]="Choose whether closing media retains the playback queue or clears it.",
    ["Seek while dragging"]="Seek continuously while dragging the timeline rather than committing on release. Continuous seeking can increase decoding work.",
    ["Timeline previews"]="Enable thumbnail previews while interacting with the playback timeline. Generating previews uses storage and decoding resources.",
    ["Preview interval (s)"]="Set the time spacing between timeline preview samples. Shorter intervals are more precise but generate more cached images.",
    ["Chapter markers"]="Display chapter positions along the timeline when the media contains chapter metadata.",
    ["Close media"]="Stop the current media and return to the chosen interface destination without quitting KAIRO.",
    ["Playlist"]="Open the current playback queue to browse and select items.",
    ["Header clock"]="Show or hide the clock in interface headers.",
    ["24-hour clock"]="Use a 24-hour time format instead of the alternative clock format.",
    ["Show clock seconds"]="Include seconds in the header clock. This can cause more frequent UI updates.",
    ["Reduce idle UI work"]="Reduce the frequency of interface work when there is no active interaction, lowering unnecessary CPU usage.",
    ["Interface refresh rate"]="Select the target refresh rate for interface animation and playback controls. Adaptive follows the display refresh reported by mpv; it does not change video FPS.",
    ["Animation (ms)"]="Set the duration of interface transitions and hover animations. Zero minimizes animation time.",
    ["Hover controls"]="Reveal both playback bars when the pointer moves into the top or bottom control zone. Independent of auto-hide.",
    ["Auto-hide controls"]="Automatically hide both playback bars after the configured inactivity delay while video is playing. Off keeps an opened panel visible until Tab or Esc closes it.",
    ["Hide delay (ms)"]="Set how long automatic playback controls remain visible after interaction ends.",
    ["Always on top"]="Keep the player window above ordinary windows.",
    ["Window border"]="Show or hide the native window decorations.",
    ["Fullscreen"]="Toggle fullscreen playback.",
    ["Panel placement"]="Reserve space for the playback panel or overlay it on the video. Overlay preserves video area but may obscure content.",
    ["Panel opacity (%)"]="Set the background opacity of the playback panel and its Timer together. Lower values reveal more video and may reduce contrast.",
    ["Panel height (%)"]="Set the playback panel height relative to the interface. Larger panels occupy more video or window space.",
    ["Navigation sounds"]="Enable short UI feedback sounds without changing media volume. The Windows sound worker preloads the samples.",
    ["Sound style"]="Choose Crystal (short, higher click) or Soft (lower, gentler click).",
    ["UI sound volume (%)"]="Adjust the gain of navigation samples independently of media volume. Zero silences feedback.",
    ["Interface scale (%)"]="Change the size of the whole interface relative to the window. Larger values reduce the amount of content that fits.",
    ["Text size (%)"]="Scale most interface text independently of the overall UI. Large text can require more horizontal space.",
    ["Font weight"]="Choose the weight of interface text while preserving the configured font family.",
    ["Color presets"]="Create, edit, apply and restore named color presets. Each color opens the visual picker with an exact hexadecimal input.",
    ["Color theme"]="Select the interface color palette independently of the icon collection.",
    ["Icon theme"]="Select the main-menu icon collection. Missing assets fall back individually without changing your preference.",
    ["Icon size"]="Adjust the visual size of bitmap menu icons.",
    ["Icon coloration"]="Choose original asset colors or monochrome icons.",
    ["Icon opacity (%)"]="Adjust the transparency of bitmap icons. Lower opacity can reduce readability.",
    ["Bevel intensity (%)"]="Adjust the contrast of lit and shaded edges on interface surfaces. Higher values emphasize depth.",
    ["Gradient quality"]="Choose the complexity of drawn gradients. Smooth uses more drawing work than Fast and can reduce visible banding.",
    ["Live theme preview"]="Show or hide the small appearance preview beside the settings list.",
    ["Image format"]="Choose the file format for screenshots. PNG is lossless; JPEG is lossy; WebP supports efficient compression.",
    ["Capture mode"]="Choose whether screenshots include subtitles, the video alone, or the entire rendered window and UI.",
    ["Take screenshot"]="Capture an image of the current playback using the selected capture mode.",
    ["Open screenshot folder"]="Open the configured screenshot directory in Windows Explorer.",
    ["Record local history"]="Keep a local list of recently played files and web URLs with positions. URLs are stored locally; avoid private or signed links. Turning it off prevents new history records; existing entries remain.",
    ["History limit"]="Set the maximum number of recent media entries retained by KAIRO.",
    ["Thumbnails"]="Enable cached thumbnail previews in supported history and library views.",
    ["Thumbnail position (%)"]="Choose the percentage of media duration used for generating representative thumbnails.",
    ["Clear thumbnail cache"]="Remove cached previews. Original media files are not deleted; previews can be regenerated.",
    ["Recent media"]="Open the local playback history.",
    ["Clear history"]="Open the confirmation screen for clearing recent playback records. Original media files are not deleted.",
    ["Media filter"]="Restrict library results by media type or viewing progress.",
    ["Read music tags"]="Read embedded audio metadata for library organization. Reading tags can add scanning work.",
    ["Preview cache limit (MB)"]="Set the target storage limit for generated preview files. Older cached items may be pruned when the limit is exceeded.",
    ["Preview maximum age (days)"]="Set how long previews may be retained; zero disables age-based expiry.",
    ["Manage preview cache"]="View cache statistics and access cache management actions.",
    ["Export library"]="Save a copy of the library index and supported organization data to a file.",
    ["Import library"]="Read library data from a compatible exported file. Review the import before applying it.",
    ["Library layout"]="Choose a card grid or a list for supported library views.",
    ["Local cover art"]="Use available local cover images in library and music views.",
    ["Thumbnail engine"]="Choose automatic detection, FFmpeg or bundled mpv for thumbnail extraction. Availability depends on installed tools.",
    ["Media library"]="Open the library browser.",
    ["Add library folder"]="Choose a directory to include in the local media index.",
    ["Manage library"]="Open library management to inspect roots, rescan and organize the index.",
    ["Rescan library"]="Scan configured library roots again to refresh indexed files. Large folders can take time.",
    ["Default view"]="Choose the library section shown when opening the browser.",
    ["Sort order"]="Choose how the library organizes results, including title, episode or playback progress.",
    ["Track library progress"]="Record playback progress for indexed media so watched and unfinished items can be distinguished.",
    ["Resume library media"]="Resume indexed media at its saved position when available.",
    ["Completed at (%)"]="Set the progress threshold used to classify media as watched.",
    ["Include subfolders"]="Include nested directories when scanning library roots.",
    ["Library file limit"]="Set the upper number of files to index. Larger indexes require more memory and scanning work.",
    ["Indexed files"]="Read-only count of files currently in the library index.",
    ["Folder count"]="Read-only count of configured library root directories.",
    ["Shuffle queue"]="Randomize the current playback queue.",
    ["Cycle repeat"]="Cycle between available music repeat modes.",
    ["Browse artists"]="Open the artist-based library view.",
    ["Browse albums"]="Open the album-based library view.",
    ["Track metadata"]="Display the metadata of the currently playing audio track.",
    ["Open music player"]="Open the dedicated music playback interface.",
    ["Music mode"]="Choose automatic opening for audio, manual opening, or disable the dedicated mode.",
    ["Visualizer"]="Choose no visualization, spectrum, waveform or spectrogram. Visualizers can increase processing cost.",
    ["Visualizer quality"]="Choose the rendering quality of the music visualizer. High may require more processing.",
    ["Equalizer"]="Open the ten-band equalizer and its controls.",
    ["EQ automatic headroom"]="Reduce gain automatically when positive EQ boosts would otherwise risk clipping.",
    ["EQ preamp (dB)"]="Reduce signal level before equalization. Negative values provide headroom for boosted frequency bands.",
    ["Export preferences"]="Save supported KAIRO settings to an export file for backup or migration.",
    ["Import preferences"]="Load settings from a compatible export. Review before applying changes.",
    ["Version"]="Read-only version of the running mpv engine.",
    ["Resolution"]="Read-only dimensions of the currently loaded video.",
    ["Video codec"]="Read-only codec information for the current video stream.",
    ["Source FPS"]="Read-only reported frame rate of the media container; this is not the display refresh rate.",
    ["Active decoder"]="Read-only indicator of the current hardware decoding mode or decoder availability.",
    ["Dropped frames"]="Read-only count of dropped frames reported by mpv during playback.",
    ["Playback statistics"]="Open mpv's built-in playback statistics display.",
    ["Open config folder"]="Open the active KAIRO configuration directory in Windows Explorer.",
    ["Background"]="Base background color for the application. Edit as a six-digit RGB hexadecimal value.",
    ["Deep surface"]="Color for recessed surfaces and inset elements.",
    ["Panel"]="Main panel background color.",
    ["Edge"]="Color for panel borders and edge highlights.",
    ["Divider"]="Color for separators and inactive outlines.",
    ["Accent"]="Accent color used for emphasis and selected indicators.",
    ["Primary text"]="Main foreground text color. Maintain sufficient contrast against the panel.",
    ["Secondary text"]="Muted foreground text color for supplementary information.",
    ["Timer background"]="Background color of the playback time display.",
    ["Timer text"]="Foreground color of the playback time display.",
    ["Highlight"]="Color for highlighted status and warning-like indicators.",
    ["Chrome"]="Color for raised surfaces and gradient highlights.",
    ["Black"]="Darkest background and shadow color.",
}

X.descriptions['Timer style']='Choose a classic light display, glass surface or recessed dark timer.'
X.descriptions['Timer visibility']='Show or hide the time display block. Minimal layout always uses compact timestamps.'
X.descriptions['Surface material']='Choose the treatment of raised surfaces: metallic, glass or matte.'
X.descriptions['Home layout']='Choose the launcher composition: Matrix, Cross, Classic, Instrumental, Atmospheric or Editorial. Playback and media data are shared.'
X.descriptions['Motion style']='Choose eased, linear or immediate transitions.'
X.descriptions['Density']='Choose how many settings and categories fit on screen.'
X.descriptions['Interface language']='Choose English, Japanese, or the order of the two interface languages. Media titles and subtitles are unaffected.'

X.descriptions['Interface font']='Family for menu labels and interface controls. Original retains the original M PLUS design.'
X.descriptions['Timer font']='Family for elapsed and total time. Original uses Segoe UI with a conventional zero. Digits are positioned in fixed cells.'
X.descriptions['Technical font']='Family for numeric and technical status labels. Original retains Consolas.'
X.descriptions['Media title font']='Family for media names and music metadata. Original retains the existing Japanese face.'
X.descriptions['Refresh installed fonts']='Scans Windows font families asynchronously. Installed family names can also be entered manually.'
X.descriptions['Typeface preview']='Shows all four font roles at the current text scale in the actual ASS overlay.'
X.descriptions['Typography presets']='Applies a coordinated set of freely available or standard Windows font families. The list reports the actual resolved names and fallback count.'

X.descriptions['Font weight']='Original uses the selected family as-is. Regular/Bold select ASS weight. Thin/Light apply to the original M PLUS family only; for other families choose the installed face name.'

-- Practical usage and tradeoffs for each visible setting. English explanatory prose; UI labels remain bilingual.
X.setting_guidance = {
    ["Video profiles"]="Start with Original if your mpv.conf already has tuned filters. Choose a preset for a specific viewing goal; it changes several properties together.",
    ["Shader manager"]="Enable one shader at a time and compare a familiar scene. Shaders execute in order and may require a compatible GPU video output.",
    ["Hardware decoding"]="auto-safe is the conservative starting point; auto permits more hardware paths. Use no to diagnose decoder artifacts or unsupported formats. Decoder changes may require reloading the file.",
    ["Upscaling"]="ewa_lanczossharp emphasizes fine edges; ewa_lanczos is less aggressive; spline36 is a good conventional compromise; bilinear is light but softer. Only matters when enlarging the image.",
    ["Downscaling"]="Mitchell balances softness and ringing; Hermite is smoother; Spline36 preserves more sharpness but can ring; bilinear is cheap and can alias. Compare fine lines when reducing a high-resolution source.",
    ["Chroma scaling"]="ewa_lanczos can preserve more chroma detail; spline36 balances sharpness and cost; bilinear is the lightest. Most useful on subsampled YUV video, especially colored text and line art.",
    ["Debanding"]="Useful for visible steps in skies, shadows and anime gradients. Leave off when the source is clean or preserving film grain is more important; it can alter fine texture.",
    ["Video sync"]="Audio is the reliable baseline. Display-resample can improve cadence on fixed-refresh displays by slightly adjusting playback speed and audio resampling.",
    ["Interpolation"]="Use with a compatible display-resample mode when cadence judder bothers you. It is temporal blending, not AI motion synthesis; may blur moving edges.",
    ["Deinterlace"]="Enable for comb-like horizontal artifacts in genuinely interlaced sources, not ordinary progressive anime or film.",
    ["Brightness"]="Keep zero for accurate reproduction. Raise only to compensate for unusually dark material; excessive changes can wash out blacks.",
    ["Contrast"]="Keep zero by default; reduce if highlights or blacks lose detail. This is picture processing, not the monitor contrast control.",
    ["Saturation"]="Zero preserves source colors. Negative values mute colors and positive values intensify them; use modest changes for a poorly graded source.",
    ["Gamma"]="Adjust midtones when shadows look too dark without changing the display calibration. Start at zero and compare a dark scene.",
    ["Aspect ratio"]="Use Original for correct source geometry. Override only if an anamorphic or incorrectly tagged source appears squeezed or stretched.",
    ["Zoom"]="Positive values crop edges; negative values make the image smaller. Useful for deliberate reframing, not for correcting a wrong aspect ratio.",
    ["Volume normalization"]="Track tags target each track individually; album tags preserve album-relative dynamics. Dynamic uses processing instead of tags and can alter intended dynamics.",
    ["Ten-band equalizer"]="Begin with Flat; adjust one band at a time and use negative preamp/headroom when boosting bands. Large boosts can clip or distort.",
    ["Volume"]="67.67 is the KAIRO default, not a calibrated loudness level. Match to headphones or speakers; changes act on mpv output, not system volume.",
    ["Mute"]="Useful for temporary silence without changing volume. Session-only; toggling it back restores the previous output level.",
    ["Pitch correction"]="Keep on for speech and music at non-native playback speeds. Disable for a deliberate tape-speed effect.",
    ["Channels"]="auto-safe lets mpv choose a compatible output; stereo for two-channel devices, 5.1/7.1 only for matching multichannel setups. Wrong choices can change mixing.",
    ["Audio delay (s)"]="Use small increments to align voices with mouths. Positive delays audio relative to video; negative advances it. Recheck at a clear transient.",
    ["Audio tracks"]="Select a language, commentary, or alternate mix from the loaded file. Track IDs are file-specific and the choice does not change the media.",
    ["Audio device"]="Choose the default device for normal use. Explicit devices can become unavailable when unplugged; changing output may briefly interrupt sound.",
    ["Visible"]="Useful for comparing a scene without subtitles. It does not remove subtitle tracks or change automatic language selection.",
    ["Font"]="Affects text subtitles that use mpv styling. Embedded ASS typesetting and attached fonts may take precedence; this is separate from KAIRO UI typography.",
    ["Font size"]="Increase for small displays or distant viewing; reduce if lines obscure the picture. Styled ASS subtitles may ignore this unless overridden.",
    ["Subtitle scale"]="1.0 retains normal size; 0.5 halves it and 2.0 doubles it where supported. Useful for temporary adjustments without editing files.",
    ["Outline"]="A modest dark outline improves contrast against bright scenes. Large outlines can close small glyph counters and obscure fine Japanese strokes.",
    ["Shadow"]="Use a small shadow for separation from the image. Zero is cleanest when the outline already provides enough contrast.",
    ["Position (%)"]="100 places regular subtitles near the bottom; lower values move them upward. ASS positioning can override this.",
    ["Bottom margin"]="Increase when subtitles crowd the lower edge. Applies to regular mpv-styled subtitles and depends on viewport size.",
    ["Subtitle delay (s)"]="Positive values delay subtitles, negative values advance them. Use small corrections and compare speech at multiple points; drift needs a different fix.",
    ["ASS style override"]="Keep no to preserve authored styling; yes/force can replace styling, while scale is less intrusive. Incorrect overrides may break signs and karaoke.",
    ["Language preference"]="Reorder Japanese and English or add any language code in the editor. Used for automatic subtitle selection on the next loaded file.",
    ["External subtitle autoload"]="exact matches the media filename; fuzzy is broader; all loads more adjacent subtitles. no disables automatic discovery. Applies when opening files.",
    ["Subtitle tracks"]="Choose primary/secondary tracks or disable them for the current file. Does not edit the subtitle file.",
    ["Load subtitle file"]="Select a supported subtitle file. It is added to the current playback session; the source video remains unchanged.",
    ["Speed"]="1.00x is normal. Slower speeds aid study; faster speeds save time but may reduce clarity or increase decoding work.",
    ["Loop file"]="inf repeats the active item indefinitely. Turn it off when you want the playlist to advance normally.",
    ["Loop playlist"]="inf repeats the whole queue after its last item. The file-loop option is separate and takes precedence for a repeating item.",
    ["Keep open"]="yes keeps the final item open at the end; always also keeps playback open between playlist items. no permits normal end behavior.",
    ["Save position"]="mpv stores its own watch-later position on supported quit actions. KAIRO history and library progress are independent.",
    ["Resume from history"]="Useful for long episodes; turn off for always starting recent files from the beginning. Existing history entries are retained.",
    ["Seek step (s)"]="5 seconds is a practical baseline. Short steps suit dialogue; larger steps suit long recordings. Exact seeking may depend on source keyframes.",
    ["Volume step"]="Small values give precise adjustments; larger values make keyboard/wheel changes faster. This does not change maximum volume.",
    ["Close media destination"]="Context tries to restore the launching library when applicable; Home always opens Matrix; Library opens the browser.",
    ["Queue on close media"]="Keep preserves the existing playlist when closing the media. Clear removes queue entries, not files on disk.",
    ["Seek while dragging"]="Off commits on release and avoids repeated decoder seeks. On provides moving previews but can stutter on long-GOP or network media.",
    ["Timeline previews"]="Disable to avoid extraction overhead or when artwork is sufficient. Previews are cached and may not be available immediately.",
    ["Preview interval (s)"]="Shorter intervals improve scrub-preview precision at the cost of more extraction and cache entries; 10 seconds is balanced.",
    ["Chapter markers"]="Shows ticks for embedded chapters only. It does not generate new chapters or modify media metadata.",
    ["Close media"]="Use when finishing a file without quitting the application. The configured destination and queue policy determine what happens next.",
    ["Playlist"]="Select an entry to play it. Use shuffle/repeat in Music for queue ordering; this view does not edit source files.",
    ["Header clock"]="Turn off for more header space or fewer time updates. Only visible in framed interfaces, not clean video.",
    ["24-hour clock"]="On uses 00–23 hours; Off uses 12-hour time with an AM/PM suffix. The clock follows local system time.",
    ["Show clock seconds"]="Off is less visually busy; On is useful when you want a precise clock and makes the header change each second.",
    ["Reduce idle UI work"]="Keep on to lower idle CPU use. Disable temporarily to diagnose refresh or animation issues; it does not change video quality.",
    ["Interface refresh rate"]="Adaptive follows the monitor; choose a fixed rate to limit UI work. Idle screens avoid unnecessary redraws. This is a scheduler target, not guaranteed VSync.",
    ["Animation (ms)"]="120 ms gives short transitions; zero removes their duration. Instant motion style also disables transitions regardless of this value.",
    ["Hover controls"]="Off leaves opening controls to explicit shortcuts or clicks. Music uses its own persistent dock.",
    ["Auto-hide controls"]="Pinned controls, paused video, pointer over either bar and active dragging prevent automatic hiding. The delay starts again after interaction ends. Tab and Esc can still close controls manually.",
    ["Hide delay (ms)"]="Longer delay keeps video controls visible after interaction ends. Only applies when Auto-hide controls is On; paused and pinned controls are exempt.",
    ["Always on top"]="Use for reference playback above other windows. Turn off for normal multitasking; changes affect native window stacking.",
    ["Window border"]="Hide for a cleaner window but retain keyboard/window-manager shortcuts for moving and closing it.",
    ["Fullscreen"]="F11 switches the native fullscreen state. It does not alter playback resolution or the file.",
    ["Panel placement"]="Reserved shrinks the video viewport to keep content unobscured; Overlay keeps its area and may cover subtitles. Music reserves space for its dock.",
    ["Panel opacity (%)"]="100 is opaque. Lower values reveal video beneath the overlay. The Timer always uses the same opacity, so both surfaces remain coordinated.",
    ["Panel height (%)"]="18% is balanced for the compact video dock. Increase when using larger type; lower to preserve more viewing area. A minimum dock height protects controls.",
    ["Navigation sounds"]="The worker is started when enabled and stops when disabled. Very rapid actions are coalesced rather than queued; initial worker startup can still take time.",
    ["Sound style"]="Both are short original samples preloaded by the navigation sound worker. Changes affect subsequent UI actions, not the playing media.",
    ["UI sound volume (%)"]="Use a lower value for subtle feedback. The sound worker adjusts the samples only when the gain changes; the current media is unaffected.",
    ["Interface scale (%)"]="100% preserves the designed proportions. Higher values enlarge controls but reduce available logical space; test small windows.",
    ["Text size (%)"]="Adjust only when the chosen typeface appears unusually small or large. Values above 100% can truncate long labels in fixed-width controls.",
    ["Font weight"]="Regular and Bold use ASS weight. Thin/Light are intended for the original M PLUS family; for another family choose its installed face explicitly.",
    ["Color presets"]="Create a preset from the active palette, or edit an existing one. Use the picker or exact RGB input. Apply saves the edited color and selects that preset; Cancel discards the draft. Built-ins can be restored; custom names can be deleted.",
    ["Color theme"]="Emerald is the reference palette. Other palettes recolor the same Matrix layout; they do not change navigation or playback.",
    ["Icon theme"]="Choose the visual style of launcher assets. Incomplete collections fall back per icon, not by changing your selected pack.",
    ["Icon size"]="40 is the starting point for Matrix. Smaller values are quieter; larger values can crowd labels or look blurry if the source is low resolution.",
    ["Icon coloration"]="Original preserves asset colors; Monochrome uses the neutral variant of supported bitmap icons. Neither changes the Emerald palette.",
    ["Icon opacity (%)"]="Keep 100 for legibility. Lower values make icons recede but can be hard to distinguish on dark or selected tiles.",
    ["Bevel intensity (%)"]="50 gives restrained edge relief. Reduce for flatter surfaces; increase only when separation is otherwise unclear.",
    ["Gradient quality"]="Smooth reduces visible bands using more overlay work. Fast is useful for low-performance systems; compare static chrome and animation.",
    ["Surface material"]="Metallic retains the original hardware-like shading. Glass lifts highlights; Matte reduces contrast between gradient endpoints.",
    ["Motion style"]="Fluid uses eased transitions, Classic linear motion, Instant removes transition time. This changes interface motion, not media playback.",
    ["Density"]="Compact fits more settings and categories by reducing row height; Comfortable provides larger targets. Both adapt to available height and text size, including search results.",
    ["Timer visibility"]="Disable to free transport space. The Minimal playback layout always uses smaller timestamps rather than the large block.",
    ["Timer style"]="Classic uses a light display; Glass lifts its highlights; Recessed uses a darker surface. Compare with the chosen font and opacity.",
    ["Live theme preview"]="Displays a small palette specimen when sufficient horizontal space is available. Disable for more room for settings labels.",
    ["Interface language"]="JP / EN and EN / JP display both languages in different order. Single-language modes give labels more space; media text is not translated.",
    ["Interface font"]="Use a face covering both Japanese and Latin characters. Preview a long bilingual label before committing; nonmatching glyphs may use libass fallback.",
    ["Timer font"]="Choose conventional-zero numerals such as Segoe UI or a detected D-DIN face. Fixed digit cells prevent time readouts shifting each second.",
    ["Technical font"]="Use a compact face with clear punctuation and units. A monospaced slashed zero can be useful here even when undesirable in the Timer.",
    ["Media title font"]="A Japanese-capable proportional family suits song, album and video titles. Long names may be clipped to protect adjacent controls.",
    ["Refresh installed fonts"]="Scan again after installing fonts. A failed scan retains the last valid inventory; manual family entry remains available.",
    ["Typeface preview"]="Compare UI labels, elapsed time, technical units and media titles together using the actual overlay. Check Japanese glyphs and clipping at your scale.",
    ["Typography presets"]="Presets use open or Windows system families only. Missing faces use Original and the displayed list reports that fallback; manually select any installed family.",
    ["Image format"]="PNG preserves exact pixels; JPEG trades detail for smaller size; WebP can be efficient. Applies to new screenshots, not existing images.",
    ["Capture mode"]="With subtitles includes rendered subtitles; Video only excludes them; Window + UI captures the displayed window. Choose for documentation or clean frames.",
    ["Take screenshot"]="Requires an active image/video output. The configured format, mode and screenshot directory determine the result.",
    ["Open screenshot folder"]="Opens the configured folder; no screenshots are created. If it is missing, capture a frame first or check the screenshot path.",
    ["Record local history"]="Off prevents new recent entries but does not delete existing ones. Use Clear history separately if you want to remove them.",
    ["History limit"]="Lowering this can trim older history entries. Increase for a larger recent list; independent of the indexed library.",
    ["Thumbnails"]="Preview images can take decoding and storage work. Disable for a text-first interface or to reduce background extraction.",
    ["Thumbnail position (%)"]="20% samples early content after possible intros. Increase for a later representative frame; affects newly generated previews.",
    ["Clear thumbnail cache"]="Use to reclaim preview storage or resolve stale images. Preview regeneration may take time; source files and index remain.",
    ["Recent media"]="Resume a locally recorded item or inspect its last progress. It is separate from Library and the current queue.",
    ["Clear history"]="Deletes recent records after confirmation. Use only if you no longer want their recorded positions; media and library files remain.",
    ["Media filter"]="All shows everything; Video/Music limit kind; progress filters use library tracking. A filter can hide entries without deleting them.",
    ["Read music tags"]="Enable for artist/album grouping and track ordering where metadata is available. Disable for faster filename-only scanning.",
    ["Preview cache limit (MB)"]="500 MB is a reasonable starting cap. Larger caches reduce regeneration; smaller caps can cause frequent pruning.",
    ["Preview maximum age (days)"]="0 disables age-based expiry while size-based pruning still applies. Shorter periods may regenerate old artwork more often.",
    ["Manage preview cache"]="Inspect cache counts and size before clearing. Cached images are disposable; original artwork and media are not removed.",
    ["Export library"]="Export index/organization data for backup. It does not package the actual media; paths must remain accessible when imported.",
    ["Import library"]="Review the staged import before confirming. Existing paths on another computer may not exist; keep an export backup first.",
    ["Library layout"]="Cards emphasize artwork; List is compact; Details prioritizes metadata; Cover flow emphasizes horizontal browsing where supported.",
    ["Local cover art"]="Uses recognized adjacent images or selected artwork. Disable to avoid local-cover lookups; no source images are deleted.",
    ["Thumbnail engine"]="Auto selects an available extractor; FFmpeg and Bundled mpv force a particular path. Use Auto unless extraction fails.",
    ["Media library"]="Open the indexed collection, not the filesystem. Add folders and rescan if media is absent.",
    ["Add library folder"]="Adds a root to the index; scans according to the current recursion and file limits. Files stay in their original locations.",
    ["Manage library"]="Inspect roots and organize indexed entries. Removing an indexed entry is not equivalent to deleting its source file.",
    ["Rescan library"]="Use after adding, moving or removing files. Discovery precedes metadata work; large roots can take longer.",
    ["Default view"]="Sets the initial library section; current navigation context may be retained during a session.",
    ["Sort order"]="Title is alphabetical; Episode uses parsed episode ordering; Progress and Recently watched depend on recorded playback data.",
    ["Track library progress"]="Records positions for indexed items. Turning off does not erase previous progress; progress filters may become stale.",
    ["Resume library media"]="On seeks to a recorded position when opening indexed media. Turn off for always starting from the beginning.",
    ["Completed at (%)"]="95% tolerates credits. Raise toward 100 for strict completion or lower for long trailing credits.",
    ["Include subfolders"]="On recursively scans nested directories. Off only includes files directly beneath roots; rescan for changes to take effect.",
    ["Library file limit"]="Protects scan time and memory on large roots. Increase only if your intended collection exceeds the cap, then rescan.",
    ["Indexed files"]="Counts index entries, not verified playable files or playlist items. Rescan after filesystem changes.",
    ["Folder count"]="Counts root folders, not every discovered subdirectory. Manage library to inspect or remove roots.",
    ["Shuffle queue"]="Randomizes the current queue. Use only when you do not need album sequence; does not change filenames or tags.",
    ["Cycle repeat"]="Changes the file/playlist repeat state. Use One for a track, All for a queue, Off for normal progression.",
    ["Browse artists"]="Uses library artist metadata when available; enable Read music tags and rescan if grouping is incomplete.",
    ["Browse albums"]="Uses album/artist metadata and track order from the index. Add your music folders first.",
    ["Track metadata"]="Shows information from the current audio file. Missing fields usually mean tags are absent or unsupported.",
    ["Open music player"]="Available for audio-only playback. Opens the dedicated music presentation without restarting the file.",
    ["Music mode"]="Auto opens Music for audio-only files; Manual permits explicit opening; Off avoids automatically applying visualizers.",
    ["Visualizer"]="Off emphasizes artwork; Spectrum displays frequency energy, Waveform amplitude over time, Spectrogram frequency history. Uses an audio/video filter graph and may increase load.",
    ["Visualizer quality"]="Balanced uses a panoramic 768×192 graph at 24 fps; High uses 1280×320 at 30 fps. Use Balanced if playback stutters.",
    ["Equalizer"]="Start Flat and use modest gains. Positive boosts consume headroom; compare with bypass at matched loudness.",
    ["EQ automatic headroom"]="On reduces gain to compensate for positive EQ boosts. Off leaves gain management to the manual preamp.",
    ["EQ preamp (dB)"]="0 dB is no manual attenuation. Negative values leave space for EQ boosts; excessive reduction makes output quieter.",
    ["Export preferences"]="Use before experimenting with major changes. The export contains supported preferences, not media, history or a full installation.",
    ["Import preferences"]="Validate and review before confirming. Local font names may not exist on another machine; legacy launchers are normalized to Matrix.",
    ["Version"]="Useful when reporting rendering or compatibility bugs. Identifies mpv, not the KAIRO module revision.",
    ["Resolution"]="Reports source video dimensions, not current display or window size. Audio-only files may have no ordinary video dimensions.",
    ["Video codec"]="Reports the active source codec when present. Codec alone does not indicate whether hardware decoding is active.",
    ["Source FPS"]="Compare with display refresh when diagnosing cadence. Variable-frame-rate sources may not match a single reported rate.",
    ["Active decoder"]="Use to check actual hardware decoding rather than requested policy. A fallback can occur when the codec or driver is unsupported.",
    ["Dropped frames"]="Watch for a rising count during playback, not just the total. Decoder, rendering or system load can contribute.",
    ["Playback statistics"]="Shows mpv diagnostics useful for checking timing, decoding and GPU load. Toggle again to dismiss; no media changes.",
    ["Open config folder"]="Opens the active configuration root. Back up before editing; preference files are independent of the source media.",
}

for _,cat in ipairs(cats) do if cat.e=='Keybinds' then for _,r in ipairs(cat.rows) do
    X.descriptions[r.e]=X.descriptions[r.e] or r.key_help
    X.setting_guidance[r.e]=X.setting_guidance[r.e] or ('Default shortcut: '..r.default_key..'. Select to edit in input.conf; enter an empty value to unbind. Core navigation is protected. Reset removes editor overrides.')
end end end

for e,d in pairs({["Playback OSD"]={"Show themed feedback for playback events instead of the standard mpv OSD.","Off restores the prior mpv OSD level. Error notices remain available."},["OSD duration (ms)"]={"Set how long playback feedback stays visible.","500 ms is brief; 1500 ms is balanced; 5000 ms allows more reading time."},["OSD position"]={"Choose where playback feedback appears.","Top positions avoid subtitles; Bottom center sits above the playback dock; Center is most prominent."},["OSD opacity (%)"]={"Control the background opacity of playback feedback.","Higher values improve readability on bright video. This does not change dock opacity."}}) do X.descriptions[e]=d[1];X.setting_guidance[e]=d[2] end

X.descriptions['Bookmark markers']='Show saved bookmark positions on the playback timeline.'
X.setting_guidance['Bookmark markers']='Turn off to reduce timeline clutter. Bookmarks remain saved and accessible from the Bookmarks menu; chapter markers are independent.'

X.japanese_help={
    ["Video profiles"]={"映像処理をまとめて変更するプリセットを選びます。","既存の mpv.conf を使う場合は Original から始め、画質や GPU 負荷を比較してください。"},
    ["Shader manager"]={"利用可能な GLSL シェーダーを管理します。","一つずつ有効にして同じ場面を比較してください。複数の処理は GPU 負荷を増やします。"},
    ["Hardware decoding"]={"圧縮映像をハードウェアで復号する方式を選択します。","通常は auto-safe。問題が出る場合は no で CPU 復号を試し、必要ならファイルを開き直してください。"},
    ["Upscaling"]={"映像を拡大する際の補間フィルターを選びます。","ewa_lanczossharp は輪郭を強調し、spline36 は比較的軽量です。bilinear は軽い反面、ぼやけやすくなります。"},
    ["Downscaling"]={"映像を縮小する際のフィルターを選びます。","Mitchell はバランス型、Hermite は滑らか、Spline36 は輪郭が明瞭です。細い線で比較してください。"},
    ["Chroma scaling"]={"低解像度の色差情報を補間する方式を選択します。","色付きの文字やアニメの輪郭で差が出やすくなります。GPU 負荷と画質を比較してください。"},
    ["Debanding"]={"空や影などの滑らかな階調に現れる段差を軽減します。","段差がない映像や粒状感を残したい作品では無効を推奨します。細部が軟化する場合があります。"},
    ["Video sync"]={"映像と音声、または映像とディスプレイの同期方式を選びます。","audio が基本です。display-resample は再生速度と音声をわずかに調整し、表示周期とのずれを減らします。"},
    ["Interpolation"]={"表示周期に合わせてフレームを時間方向に補間します。","対応する同期方式で使います。AI による中間フレーム生成ではなく、動く輪郭がぼやける場合があります。"},
    ["Deinterlace"]={"インターレース映像をプログレッシブ映像に変換します。","櫛状の横線が実際に見える素材でのみ有効にしてください。"},
    ["Brightness"]={"映像の明るさを調整します。","初期値の 0 が基準です。過度に上げると黒が浮きます。モニターのバックライト設定とは別です。"},
    ["Contrast"]={"映像の明暗差を調整します。","通常は 0 のままにします。暗部や明部の階調が失われないよう注意してください。"},
    ["Saturation"]={"映像の色の強さを調整します。","0 は原色を保持し、負の値で彩度が下がります。必要な場合だけ小さく変更してください。"},
    ["Gamma"]={"主に中間調の明るさを調整します。","0 を基準に暗い場面で比較します。ディスプレイの校正とは別です。"},
    ["Aspect ratio"]={"映像の縦横比を上書きします。","Original は素材の比率を保持します。誤った比率を選ぶと人物や円が変形します。"},
    ["Zoom"]={"映像を中心から拡大・縮小します。","0 が元の大きさです。正の値は周辺を切り取り、負の値は映像を縮小します。"},
    ["Volume normalization"]={"音量正規化方式を選びます。","Track tags は曲ごと、Album tags はアルバム内の音量差を維持します。Dynamic は音量変化自体に影響します。"},
    ["Ten-band equalizer"]={"10 バンドの周波数特性を調整します。","Flat から一つずつ調整し、増幅時はプリアンプを下げてクリッピングを避けてください。"},
    ["Volume"]={"mpv の再生音量を調整します。","Windows のシステム音量とは独立しています。67.67 は基準設定であり、校正された音圧ではありません。"},
    ["Mute"]={"音量設定を保ったまま一時的に消音します。","解除すると以前の再生音量に戻ります。"},
    ["Pitch correction"]={"再生速度を変更しても音程を保ちます。","会話や音楽の速度変更では通常有効にします。無効にすると速度に応じて音程も変化します。"},
    ["Channels"]={"音声出力のチャンネル構成を指定します。","auto-safe が基本です。5.1 や 7.1 は対応する機器で使用してください。"},
    ["Audio delay (s)"]={"映像に対する音声の遅延を秒単位で調整します。","正の値で音声が遅れ、負の値で早まります。口の動きなどを基準に微調整してください。"},
    ["Audio tracks"]={"現在のファイルの音声トラックを選択します。","言語、解説音声、別ミックスなどを切り替えます。元のファイルは変更しません。"},
    ["Audio device"]={"mpv が使用する音声出力機器を選択します。","通常は既定の機器を使います。機器の取り外しや切替時に一時的に音が途切れる場合があります。"},
    ["Visible"]={"選択中の字幕を表示・非表示にします。","字幕トラック自体は削除されず、言語優先順位にも影響しません。"},
    ["Font"]={"mpv のスタイルを使う字幕の書体を指定します。","ASS の埋め込み書体や指定書体が優先される場合があります。UI の書体とは別です。"},
    ["Font size"]={"字幕の基本文字サイズを変更します。","画面サイズや視聴距離に合わせて調整します。ASS 字幕の指定サイズが優先されることがあります。"},
    ["Subtitle scale"]={"字幕の表示倍率を変更します。","1.0 が標準、0.5 が半分、2.0 が2倍です。字幕形式と上書き設定によって効果が異なります。"},
    ["Outline"]={"字幕の縁取りの太さを調整します。","明るい映像では適度な縁取りが有効です。太すぎると細い文字が読みにくくなります。"},
    ["Shadow"]={"字幕の影の位置を調整します。","0 で影のずれをなくします。縁取りで十分な場合は小さい値が適しています。"},
    ["Position (%)"]={"通常字幕の縦方向の位置を設定します。","100 は画面下部です。数値を下げると上に移動します。ASS の位置指定が優先される場合があります。"},
    ["Bottom margin"]={"通常字幕の下側の余白を調整します。","字幕が下端に近すぎるときに増やします。ASS の独自レイアウトには適用されない場合があります。"},
    ["Subtitle delay (s)"]={"字幕の表示時刻を秒単位で調整します。","正の値で遅れ、負の値で早まります。時間とともにずれが増える場合は別の補正が必要です。"},
    ["ASS style override"]={"ASS 字幕の埋め込みスタイルを上書きする範囲を指定します。","no で作者の組版を保持します。強制上書きは看板やカラオケの表示を崩す場合があります。"},
    ["Language preference"]={"字幕の自動選択で優先する言語順を指定します。","日本語・英語の優先順位を変更し、任意の言語コードを追加できます。UI 言語には影響しません。"},
    ["External subtitle autoload"]={"同じフォルダーにある外部字幕の自動読込方式を選択します。","exact は同名、fuzzy は類似名、all は広範囲、no は自動読込なしです。"},
    ["Subtitle tracks"]={"現在の主字幕・第二字幕を選択します。","表示やトラック選択を変更するだけで、字幕ファイルは編集しません。"},
    ["Load subtitle file"]={"外部字幕ファイルを現在の再生に追加します。","対応する字幕形式を選択してください。元の動画は変更しません。"},
    ["Speed"]={"再生速度を変更します。","1.00x が通常速度です。音程補正は別に設定でき、高速再生では復号負荷が増える場合があります。"},
    ["Loop file"]={"現在のファイルを繰り返し再生します。","inf は無限リピートです。通常の次項目への移動に戻すには無効にしてください。"},
    ["Loop playlist"]={"再生一覧全体を繰り返します。","inf は最後の項目の後に先頭に戻ります。単一ファイルのリピートとは別です。"},
    ["Keep open"]={"再生終了後にウィンドウや最後のフレームを保持する条件を選びます。","yes は最後の項目、always は項目間でも保持します。no は通常の終了動作です。"},
    ["Save position"]={"mpv の終了時に再生位置を保存する機能を設定します。","KAIRO 独自の履歴・ライブラリ進捗とは別です。"},
    ["Resume from history"]={"履歴から再生するときに記録位置から再開します。","無効にすると先頭から開きます。既存の履歴は消えません。ライブ配信などシークできない媒体では再開できません。"},
    ["Seek step (s)"]={"通常の早送り・早戻し一回あたりの秒数を指定します。","短い間隔は台詞の確認、長い間隔は長時間の動画に向いています。"},
    ["Volume step"]={"通常の音量操作一回あたりの変化量を指定します。","小さい値ほど細かく、大きい値ほど素早く調整できます。"},
    ["Close media destination"]={"再生を終了した際に戻る画面を指定します。","Context は元の文脈、Home はメニュー、Library はライブラリです。"},
    ["Queue on close media"]={"現在の媒体を閉じた後に再生一覧を保持するか指定します。","Keep は一覧を残し、Clear は一覧を空にします。元ファイルは削除しません。"},
    ["Seek while dragging"]={"タイムラインをドラッグしている間もシークするか指定します。","無効ではボタンを離した時点で移動します。ネット配信や重い映像では負荷を抑えられます。"},
    ["Timeline previews"]={"タイムライン上に位置のサムネイルを表示します。","有効では画像生成とキャッシュが必要です。不要なら無効にして負荷を減らせます。"},
    ["Preview interval (s)"]={"プレビュー画像を抽出する時間間隔を指定します。","短い間隔は位置が正確になりますが、画像数とキャッシュ容量が増えます。"},
    ["Chapter markers"]={"タイムラインにチャプターの位置を表示します。","チャプター情報がある媒体のみ表示されます。しおりとは独立しています。"},
    ["Bookmark markers"]={"保存したしおりの位置をタイムラインに表示します。","無効にしても保存済みのしおりは消えません。しおり一覧から移動できます。"},
    ["Close media"]={"現在の媒体の再生を終了します。","KAIRO 自体を終了せず、指定された画面へ戻ります。"},
    ["Playlist"]={"現在の再生一覧を開きます。","項目を選んで再生位置を切り替えられます。"},
    ["Interface language"]={"画面の表示言語と二言語の表示順を選びます。","日本語のみ、英語のみ、日英、英日の4種類です。作品名や字幕の言語は変えません。"},
    ["Header clock"]={"画面上部の時計を表示・非表示にします。","非表示にすると画面が簡潔になります。"},
    ["24-hour clock"]={"時計の時刻形式を選びます。","有効では24時間表記、無効では12時間表記になります。"},
    ["Show clock seconds"]={"時計に秒を表示します。","有効にすると画面の時計部分の更新頻度が増えます。"},
    ["Reduce idle UI work"]={"操作していないときの UI 更新処理を減らします。","通常は有効を推奨します。不要な CPU 使用を抑えます。"},
    ["Interface refresh rate"]={"操作画面と再生バーの更新頻度を指定します。","自動ではモニターの周波数に追従します。固定値で処理量を抑えられます。映像の FPS は変えません。"},
    ["Animation (ms)"]={"画面切替やホバーのアニメーション時間を指定します。","短い値は素早く、長い値はゆっくり動きます。0 で即時切替になります。"},
    ["Hover controls"]={"マウスを上部または下部の操作領域へ移動した際に操作バーを表示します。","自動非表示とは独立しています。無効でも手動操作で表示できます。"},
    ["Auto-hide controls"]={"操作終了後に再生操作バーを自動で隠します。","一時停止中、固定中、ドラッグ中などは表示を維持します。無効でも Tab や Esc で隠せます。"},
    ["Hide delay (ms)"]={"操作後に操作バーを自動で隠すまでの時間を指定します。","短い値は映像を早く広く表示し、長い値は操作の余裕を増やします。"},
    ["Always on top"]={"他の通常ウィンドウより手前に表示します。","別の作業中にも映像を表示したい場合に使います。"},
    ["Window border"]={"Windows のタイトルバーやウィンドウ枠を表示します。","無効時はウィンドウ操作にキーボードや対応する操作を使用してください。"},
    ["Fullscreen"]={"全画面表示を切り替えます。","F11 でも操作できます。ウィンドウの終了とは別です。"},
    ["Panel placement"]={"操作バーを映像に重ねるか、表示領域を確保するか選択します。","Overlay は映像に重なり、Reserved は領域を確保します。字幕との重なりを確認してください。"},
    ["Panel opacity (%)"]={"再生操作バーと時間表示の背景の不透明度を調整します。","低い値は映像が透けますが、明るい映像で読みにくくなることがあります。"},
    ["Panel height (%)"]={"再生操作バーの高さを画面に対する割合で調整します。","高い値は操作しやすくなりますが、映像の表示領域が狭くなります。"},
    ["Navigation sounds"]={"UI 操作時に短い効果音を再生します。","再生中の媒体の音量とは独立しています。Windows の音声ワーカーを使用します。"},
    ["Sound style"]={"UI 効果音の種類を選びます。","Crystal は高めで短い音、Soft は低めで穏やかな音です。"},
    ["UI sound volume (%)"]={"UI 効果音のみの音量を調整します。","0 で効果音を消音します。媒体の音量には影響しません。"},
    ["Interface scale (%)"]={"画面全体の UI の大きさを調整します。","大きい値は操作しやすくなりますが、一度に表示できる内容が減ります。"},
    ["Color presets"]={"名前付き配色プリセットを作成・編集・適用します。","カラーピッカーで各色を変更でき、元の配色や別プリセットも保持できます。"},
    ["Color theme"]={"UI の配色を選択します。","アイコンコレクションとは独立しています。Universal は選択した色に合わせて変化します。"},
    ["Icon theme"]={"UI のアイコンコレクションを選択します。","Universal は金属調の画像を使用します。ほかのコレクションでは一部の機能に近い記号が使われます。"},
    ["Icon size"]={"メニューアイコンの表示サイズを変更します。","小さいウィンドウでもラベルとの余白が保たれる値を選んでください。"},
    ["Icon coloration"]={"アイコンを通常色またはモノクロで表示します。","Monochrome は配色を控えめにしたい場合に適しています。"},
    ["Icon opacity (%)"]={"アイコンの不透明度を調整します。","低い値は背景になじみますが、視認性が下がることがあります。"},
    ["Bevel intensity (%)"]={"表面の縁の明暗差を調整します。","高い値で立体感が強くなります。色の明るいテーマでは控えめな値も試してください。"},
    ["Gradient quality"]={"グラデーション描画の精度を選びます。","Smooth は滑らかですが描画負荷が高くなり得ます。負荷が気になる場合は Balanced や Fast を使います。"},
    ["Surface material"]={"盛り上がった UI 表面の質感を選びます。","Metallic は金属調、Glass は光沢、Matte は落ち着いた質感です。"},
    ["Motion style"]={"画面のアニメーションの動き方を選択します。","Fluid は緩急付き、Classic は直線的、Instant は即時切替です。"},
    ["Density"]={"画面内に表示する設定項目やカテゴリの密度を選びます。","Compact は一度に多くの項目を表示し、Comfortable は大きい操作領域を確保します。"},
    ["Timer visibility"]={"再生時の LCD 時間表示を表示・非表示にします。","非表示にすると操作バーの時間表示ブロックを取り除きます。"},
    ["Timer style"]={"LCD 時間表示の表面の質感を指定します。","Classic は明るい表示、Glass は光沢、Recessed は暗い埋込み表示です。"},
    ["Live theme preview"]={"外観設定に配色と表示例を表示します。","横幅が十分なときに表示されます。無効にすると設定一覧に広い領域を使えます。"},
    ["Interface font"]={"操作ラベルやメニューに使う書体を選択します。","インストール済みの書体を使います。日本語を表示する場合は対応する字形を持つ書体が適しています。"},
    ["Timer font"]={"経過時間と総時間に使う書体を指定します。","数字の位置を固定して表示します。数字の形や読みやすさを見本で確認してください。"},
    ["Technical font"]={"数値や技術情報に使う書体を指定します。","解像度、FPS、ステータスなどの可読性を重視してください。"},
    ["Media title font"]={"作品名や音楽のメタデータに使う書体を指定します。","日本語の作品名など、実際に表示する言語に対応する書体を選んでください。"},
    ["Font weight"]={"UI 書体の太さを指定します。","Original は選択した書体をそのまま使います。細字や太字の対応は書体によって異なります。"},
    ["Text size (%)"]={"UI の文字の大きさを全体倍率とは独立して調整します。","大きい文字は読みやすくなりますが、項目内の横幅や表示件数に影響します。"},
    ["Refresh installed fonts"]={"Windows にインストール済みの書体一覧を再取得します。","書体を追加した後に実行してください。書体名の手入力も利用できます。"},
    ["Typeface preview"]={"4種類の書体の実際の表示例を確認します。","日本語、英語、数字などを見比べてから変更してください。"},
    ["Typography presets"]={"複数の書体設定を組み合わせて適用します。","利用できない書体は既定の書体に置き換わり、実際に適用される書体名が表示されます。"},
    ["Image format"]={"画面保存画像のファイル形式を選びます。","PNG は可逆、JPEG は容量を抑えやすく、WebP は環境によって利用できます。"},
    ["Capture mode"]={"画面保存に含める要素を選択します。","字幕込み、映像のみ、ウィンドウと UI のいずれかを指定します。"},
    ["Take screenshot"]={"現在の画面の保存を mpv に要求します。","保存形式と撮影範囲は別の設定で変更できます。"},
    ["Open screenshot folder"]={"画面保存先を Windows のエクスプローラーで開きます。","KAIRO の設定フォルダー内の screenshots を表示します。"},
    ["Record local history"]={"最近再生したローカル媒体とウェブ URL を記録します。","無効にすると新規記録を停止します。URL はローカルに保存されるため、認証情報や期限付きリンクの使用に注意してください。"},
    ["History limit"]={"保持する最近の再生履歴の最大件数を指定します。","上限を超えると古い項目から整理されます。元の媒体は削除しません。"},
    ["Thumbnails"]={"履歴やライブラリなどにプレビュー画像を表示します。","無効にすると画像抽出と表示の負荷を減らせます。"},
    ["Thumbnail position (%)"]={"媒体から代表画像を抽出する位置を指定します。","冒頭の黒画面などを避けるため、作品に応じて抽出位置を変更してください。"},
    ["Clear thumbnail cache"]={"生成済みのプレビュー画像を削除します。","元のファイルは削除せず、必要になった画像は再生成されます。"},
    ["Recent media"]={"最近再生したファイルとウェブ媒体の履歴を開きます。","項目を選んで再生します。記録位置からの再開は設定で切り替えられます。"},
    ["Clear history"]={"ローカルの再生履歴を消去します。","確認後に履歴を削除します。元ファイルやライブラリは変更しません。"},
    ["Media filter"]={"ライブラリに表示する媒体の条件を選択します。","映像、音楽、未視聴、途中、視聴済みなどで絞り込めます。"},
    ["Read music tags"]={"音楽ファイルのタグを読み取るか指定します。","有効にするとアーティストやアルバム情報を利用できますが、索引更新に時間がかかる場合があります。"},
    ["Preview cache limit (MB)"]={"プレビュー画像キャッシュの容量上限を指定します。","上限を超えると古い画像から整理します。大きい値では再生成を減らせます。"},
    ["Preview maximum age (days)"]={"プレビューキャッシュを保持する日数を指定します。","0 は日数による削除なしです。容量上限は別に適用されます。"},
    ["Manage preview cache"]={"プレビュー画像の使用容量と管理操作を開きます。","必要に応じてキャッシュを確認、整理または消去できます。"},
    ["Export library"]={"ライブラリの索引データを書き出します。","メディア本体をコピーする機能ではありません。ファイルのパスや整理情報を含みます。"},
    ["Import library"]={"書き出したライブラリ索引を読み込みます。","読み込むデータと確認画面を確認してください。元の媒体は移動しません。"},
    ["Library layout"]={"ライブラリの表示形式を選びます。","Cards は画像、List は一覧、Details は詳細、Cover flow はカバー中心の表示です。"},
    ["Local cover art"]={"ローカルのカバー画像を利用します。","有効時は対応するフォルダー画像や作品のカバーを探します。画像がない場合は代替表示になります。"},
    ["Thumbnail engine"]={"プレビュー抽出に利用する処理系を指定します。","Auto は利用可能な方式を選択します。FFmpeg が使えない場合は同梱 mpv を試してください。"},
    ["Media library"]={"索引登録済みの媒体を閲覧します。","シリーズ、映画、音楽、フォルダーなどの分類で探せます。"},
    ["Add library folder"]={"ライブラリの検索対象フォルダーを追加します。","元のファイルは移動しません。一時的に再生するだけなら File browser が便利です。"},
    ["Manage library"]={"登録フォルダーと索引を管理します。","不要な登録先の削除や索引更新を行えます。媒体本体は削除しません。"},
    ["Rescan library"]={"登録先を再検索して索引を更新します。","新しいファイルを追加した後やフォルダー構成が変わったときに実行してください。"},
    ["Default view"]={"ライブラリを開く際の最初の分類を指定します。","よく使う分類を選ぶと目的の媒体に素早くアクセスできます。"},
    ["Sort order"]={"ライブラリ項目の並び順を指定します。","作品名、日付などの用途に応じて選択してください。"},
    ["Track library progress"]={"ライブラリの再生進捗を記録します。","途中や視聴済みなどの分類に利用します。無効でも既存の記録は保持されます。"},
    ["Resume library media"]={"ライブラリから媒体を開く際に記録位置から再開します。","無効にすると通常は先頭から再生します。履歴からの再開とは別です。"},
    ["Completed at (%)"]={"視聴済みとみなす再生進捗の割合を指定します。","エンディング後に余白がある作品などでは閾値を調整してください。"},
    ["Include subfolders"]={"索引検索時にサブフォルダーを含めるか指定します。","階層化されたライブラリでは通常有効にします。大規模な階層では検索時間が増えます。"},
    ["Library file limit"]={"索引に登録するファイル数の上限を指定します。","大きい値はより多くの媒体を登録できますが、処理時間やメモリ使用量が増えます。"},
    ["Indexed files"]={"索引登録済みファイルの件数を表示します。","参照用の値です。登録先の管理や再検索で更新されます。"},
    ["Folder count"]={"ライブラリに登録済みの検索先フォルダー数を表示します。","登録先を確認するにはライブラリ管理を開いてください。"},
    ["Shuffle queue"]={"現在の再生一覧をシャッフルします。","一覧の順番を変更します。元の音楽ファイルは変更しません。"},
    ["Cycle repeat"]={"音楽再生のリピート方式を切り替えます。","現在の曲、一覧全体などの繰り返し状態を確認してください。"},
    ["Browse artists"]={"ライブラリのアーティスト分類を開きます。","音楽タグの読込状態によって表示内容が異なります。"},
    ["Browse albums"]={"ライブラリのアルバム分類を開きます。","アルバムやアーティストのタグが分類に使われます。"},
    ["Track metadata"]={"現在の楽曲のタグや技術情報を表示します。","タグの有無によって表示できる情報が異なります。"},
    ["Open music player"]={"音楽専用の再生画面を開きます。","音楽再生時の操作や情報を専用レイアウトで確認できます。"},
    ["Music mode"]={"音楽専用画面を開く条件を指定します。","Auto は音声のみの媒体で自動表示、Manual は手動で開き、無効では自動表示を停止します。"},
    ["Visualizer"]={"音声の可視化方式を選択します。","Spectrum、Waveform、Spectrogram は処理が必要です。不要なら Off にしてください。"},
    ["Visualizer quality"]={"音声可視化の描画品質を調整します。","Balanced は 768×192・24 fps、High は 1280×320・30 fps です。"},
    ["Equalizer"]={"音声イコライザーの調整画面を開きます。","増幅は控えめにし、歪みが出る場合はプリアンプを下げてください。"},
    ["EQ automatic headroom"]={"イコライザー増幅時に自動で音量の余裕を確保します。","有効では帯域増幅によるクリッピングを抑えやすくなります。"},
    ["EQ preamp (dB)"]={"イコライザーに入る音声の全体レベルを調整します。","負の値で余裕を確保できます。大きな帯域増幅と併用する場合に有効です。"},
    ["Export preferences"]={"KAIRO の設定を書き出します。","現在の設定を保存して他の環境や復元に利用できます。媒体そのものは書き出しません。"},
    ["Import preferences"]={"書き出した設定を読み込みます。","確認画面で変更内容を確認してください。既存の媒体は削除しません。"},
    ["Version"]={"使用中の mpv のバージョンを表示します。","不具合報告や対応機能の確認に利用します。"},
    ["Resolution"]={"現在の映像の解像度を表示します。","元の映像サイズの参照用です。ウィンドウサイズとは別です。"},
    ["Video codec"]={"再生中の映像コーデックを表示します。","復号方式や対応状況の確認に利用できます。"},
    ["Source FPS"]={"媒体のフレームレートを表示します。","ディスプレイのリフレッシュレートや UI の更新頻度とは別の値です。"},
    ["Active decoder"]={"現在使用中のハードウェア復号方式を表示します。","選択した設定ではなく、実際に利用可能となった方式の確認に使います。"},
    ["Dropped frames"]={"描画落ちの数を表示します。","増加する場合は映像処理負荷や同期方式などを確認してください。"},
    ["Playback statistics"]={"mpv の再生統計オーバーレイを開きます。","復号、同期、レンダリングの情報を調査する際に使います。"},
    ["Open config folder"]={"mpv の設定フォルダーをエクスプローラーで開きます。","設定ファイルや KAIRO のデータを確認できます。手動変更前にはバックアップを推奨します。"},
    ["Playback OSD"]={"再生操作の結果を KAIRO の画面表示で通知します。","無効では従来の mpv の表示レベルに戻ります。エラー通知は引き続き表示されます。"},
    ["OSD duration (ms)"]={"再生操作通知の表示時間を指定します。","短い値は素早く消え、長い値は読む時間を増やします。"},
    ["OSD position"]={"再生操作通知を表示する位置を指定します。","字幕との重なりを避けるには上部が便利です。下中央は操作バーの上に表示します。"},
    ["OSD opacity (%)"]={"再生操作通知の背景の不透明度を調整します。","明るい映像では高い値が読みやすくなります。操作バーの透明度とは独立しています。"},
}
X.japanese_key_help={
    "どの画面からでも設定を開きます。",
    "設定画面で項目を検索します。",
    "ライブラリ、しおり、お気に入り、履歴、再生一覧、設定を検索します。",
    "Matrix メニューを開きます。再生中はもう一度押すと戻ります。",
    "現在の媒体と描画処理の情報を確認します。",
    "前の画面に戻るか、メニューを閉じて再生画面に戻ります。",
    "選択中の項目を実行します。",
    "再生と一時停止を切り替えます。",
    "消音を切り替えます。",
    "字幕の表示を切り替えます。",
    "左に移動するか、再生中は早戻しします。",
    "右に移動するか、再生中は早送りします。",
    "上に移動するか、再生中は音量を上げます。",
    "下に移動するか、再生中は音量を下げます。",
    "再生位置を保存してプレイヤーを終了します。",
    "再生操作バーを表示するか、画面内の操作領域を切り替えます。",
    "最近再生した媒体を開きます。",
    "ローカルファイルを選択します。",
    "URL 入力画面を開きます。",
    "ライブラリを開きます。",
    "現在の再生一覧を開きます。",
    "音楽専用画面を開きます。",
    "音声トラックを選択します。",
    "字幕トラックを選択します。",
    "イコライザーを開きます。",
    "映像処理プリセットを開きます。",
    "映像処理あり・なしを比較します。",
    "全画面表示を切り替えます。",
    "現在の画面の保存を要求します。",
    "選択中の設定の詳細を表示します。",
    "確認後に現在のカテゴリを初期化します。",
    "現在の媒体検索条件を解除します。",
    "KAIRO を終了せずに現在の媒体を閉じます。",
    "現在の媒体のお気に入り登録を切り替えます。",
    "ライブラリ管理を開きます。",
    "内蔵ガイドを開きます。",
    "UI 描画性能のレポートを切り替えます。",
    "現在の媒体のしおり一覧を開きます。",
    "現在の再生位置を名前付きのしおりとして保存します。",
}
for i,b in ipairs(X.keybind_specs) do if X.japanese_key_help[i] then X.japanese_key_help[b[4]]=X.japanese_key_help[i] end end

X.descriptions["Discord Rich Presence"]="Share the current music track with the running Discord desktop client."
X.setting_guidance["Discord Rich Presence"]="Uses the built-in KAIRO application identity. Title, artist, album and playback time may be visible to other users according to Discord privacy settings."

X.japanese_help['Discord Rich Presence']={'Discord デスクトップアプリに再生中の楽曲情報を表示します。','アプリケーション ID の入力は不要です。公開範囲は Discord の設定に従います。'}

X.descriptions["LRCLIB lyrics"]="Fetch missing lyrics for music from LRCLIB."
X.setting_guidance["LRCLIB lyrics"]="Off by default. Sends title, artist, album and duration only; local lyrics take priority. Results are cached."
X.japanese_help["LRCLIB lyrics"]={"ローカル歌詞がない場合に LRCLIB から取得します。","初期値は無効です。曲名・アーティスト・アルバム名・再生時間のみ送信し、取得結果を保存します。"}
X.descriptions["Discord music activity"]="Show music listening activity on Discord."
X.setting_guidance["Discord music activity"]="Requires Rich Presence to be enabled."
X.japanese_help["Discord music activity"]={"Discord に音楽の再生情報を表示します。","Discord 連携の有効化が必要です。"}
X.descriptions["Discord video activity"]="Show video watching activity on Discord."
X.setting_guidance["Discord video activity"]="Requires Rich Presence to be enabled."
X.japanese_help["Discord video activity"]={"Discord に動画の視聴情報を表示します。","Discord 連携の有効化が必要です。"}
X.descriptions["Music presence details"]="Customize the main line of music activity."
X.setting_guidance["Music presence details"]="Tokens: {title}, {artist}, {album}, {type}, {status}, {duration}, {codec}."
X.japanese_help["Music presence details"]={"音楽の表示の1行目を変更します。","{title}、{artist}、{album}、{type}、{status}、{duration}、{codec} を使用できます。"}
X.descriptions["Music presence state"]="Customize the second line of music activity."
X.setting_guidance["Music presence state"]="Uses the same tokens as Music presence details."
X.japanese_help["Music presence state"]={"音楽の表示の2行目を変更します。","1行目と同じ置換項目を使用できます。"}
X.descriptions["Video presence details"]="Customize the main line of video activity."
X.setting_guidance["Video presence details"]="Tokens: {title}, {type}, {status}, {duration}, {codec}."
X.japanese_help["Video presence details"]={"動画の表示の1行目を変更します。","{title}、{type}、{status}、{duration}、{codec} を使用できます。"}
X.descriptions["Video presence state"]="Customize the second line of video activity."
X.setting_guidance["Video presence state"]="Uses the same tokens as Video presence details."
X.japanese_help["Video presence state"]={"動画の表示の2行目を変更します。","1行目と同じ置換項目を使用できます。"}
X.descriptions["Discord public artwork"]="Use public artwork URLs when available."
X.setting_guidance["Discord public artwork"]="Uses known metadata cover URLs, MusicBrainz release covers or YouTube thumbnails. Local files are never uploaded."
X.japanese_help["Discord public artwork"]={"公開画像を利用できる場合に表示します。","公開のカバー URL や MusicBrainz、YouTube のサムネイルを使用します。ローカル画像はアップロードしません。"}
X.descriptions["Music fallback artwork"]="Set a public HTTPS image URL or Discord asset key."
X.setting_guidance["Music fallback artwork"]="Used when automatic cover art is unavailable. Blank hides artwork."
X.japanese_help["Music fallback artwork"]={"音楽の代替画像を指定します。","公開 HTTPS URL または Discord の画像キーを入力します。空欄で非表示。"}
X.descriptions["Video fallback artwork"]="Set a public HTTPS image URL or Discord asset key."
X.setting_guidance["Video fallback artwork"]="Used when automatic thumbnails are unavailable. Blank hides artwork."
X.japanese_help["Video fallback artwork"]={"動画の代替画像を指定します。","公開 HTTPS URL または Discord の画像キーを入力します。空欄で非表示。"}
X.descriptions["Discord Rich Presence"]="Share music or video playback through the Discord desktop client."
X.setting_guidance["Discord Rich Presence"]="Configure separate listening and watching activities, text templates and public artwork. Uses the built-in KAIRO application identity."
X.japanese_help["Discord Rich Presence"]={"Discord に音楽や動画の再生情報を表示します。","アプリケーション ID の入力は不要です。音楽・動画の表示内容と画像を個別に設定できます。"}

X.descriptions['Discord status']='Show the current Discord connection state.'
X.setting_guidance['Discord status']='Enable Rich Presence and run Discord Desktop with activity sharing enabled. Play a song or video. Activity accepted means Discord acknowledged the request. If an error appears, open this information page to read the current diagnostic. No credentials are required.'
X.japanese_help['Discord status']={'Discord の接続状態を表示します。','Discord デスクトップ版を起動し、アクティビティの共有を有効にしてから音楽または動画を再生してください。送信済みは Discord が要求を受理した状態です。エラーの詳細は現在の状態で確認できます。アプリ登録は不要です。'}
X.descriptions['Streaming quality']='Set the format preference for online playback.'
X.setting_guidance['Streaming quality']='Applies to subsequent URLs; Automatic uses mpv defaults.'
X.japanese_help['Streaming quality']={'オンライン再生の画質を指定します。','次回の URL 再生に適用します。'}
X.descriptions['yt-dlp status']='Check the installed yt-dlp version.'
X.setting_guidance['yt-dlp status']='Uses the same executable discovery as Online Media.'
X.japanese_help['yt-dlp status']={'yt-dlp のバージョンを確認します。','オンラインメディアと同じ検索方法を使用します。'}
X.setting_guidance['Discord Rich Presence']='Enable with Discord desktop running. KAIRO has a built-in application identity; no user setup is required.'
X.japanese_help['Discord Rich Presence']={'Discord に音楽や動画の再生情報を表示します。','Discord デスクトップ版を起動し、アクティビティの共有を有効にしてから音楽または動画を再生してください。送信済みは Discord が要求を受理した状態です。エラーの詳細は現在の状態で確認できます。アプリ登録は不要です。'}

X.descriptions["Upload local music covers"]="Upload local album covers to Litterbox for Discord."
X.setting_guidance["Upload local music covers"]="Off by default. Images become accessible to anyone with the URL for up to 72 hours. Sends only a JPEG, not the audio file or its filename."
X.japanese_help["Upload local music covers"]={"アルバム画像を Litterbox に送信して Discord に表示します。","初期値は無効です。画像は最長72時間、URLを知っている人が閲覧できます。音声ファイルやファイル名は送信しません。"}
X.descriptions["Upload local video thumbnails"]="Upload a local video preview to Litterbox for Discord."
X.setting_guidance["Upload local video thumbnails"]="Off by default. A fixed preview image may reveal video content. Anyone with the URL can view it for up to 72 hours."
X.japanese_help["Upload local video thumbnails"]={"動画のプレビュー画像を Litterbox に送信します。","初期値は無効です。動画の内容が画像から分かる場合があります。最長72時間、URLを知っている人が閲覧できます。"}
X.descriptions["Discord artwork status"]="Show the current local artwork upload status."
X.setting_guidance["Discord artwork status"]="Litterbox requires no account. Images expire after 72 hours; disabling uploads cannot revoke previously published URLs."
X.japanese_help["Discord artwork status"]={"ローカル画像の送信状態を表示します。","アカウントは不要です。画像は72時間で期限切れになります。無効にしても送信済みの画像は取り消せません。"}

X.descriptions["Reset all settings"]="Restore all KAIRO settings, mpv options, and keyboard shortcuts to release defaults after confirmation."
X.setting_guidance["Reset all settings"]="Preserves your media files, indexed library folders, watch progress, recent history, favorites, bookmarks, artwork overrides, and custom color presets."
X.japanese_help["Reset all settings"]={"確認後にすべての設定とショートカットを初期状態に戻します。","メディア本体、ライブラリ索引、視聴進捗、再生履歴、お気に入り、ブックマーク、カスタム配色は保持されます。"}

X.descriptions["Minimize to tray"]="Hide the player window into the Windows notification area whenever the window is minimized."
X.setting_guidance["Minimize to tray"]="Audio playback continues in the background while interface rendering and caches are suspended to minimize RAM and CPU usage. Click the tray icon to restore."
X.japanese_help["Minimize to tray"]={"ウィンドウ最小化時にタスクバーから隠し、Windows 通知領域（システムトレイ）に格納します。","格納中は UI 描画とキャッシュを停止してメモリと CPU 負荷を最小限に抑えます。トレイアイコンから復元できます。"}

X.descriptions["Close to tray"]="Hide KAIRO into the Windows notification area when clicking the window close button instead of exiting."
X.setting_guidance["Close to tray"]="Use Exit KAIRO in the tray right-click menu or press Q to quit completely and save playback position."
X.japanese_help["Close to tray"]={"ウィンドウの閉じるボタンで終了せず、システムトレイに格納します。","完全に終了する場合はトレイメニューの Exit KAIRO または Q キーを使用してください。"}

X.descriptions["Hide to tray"]="Immediately hide the KAIRO window to the Windows notification area while keeping playback active."
X.setting_guidance["Hide to tray"]="Spawns a tiny 5 KB native Win32 tray helper only while hidden; right-click the tray icon for Play/Pause, Previous, Next, Restore, or Exit."
X.japanese_help["Hide to tray"]={"再生を継続したまま、ただちにウィンドウをシステムトレイへ格納します。","格納中のみ軽量のネイティブ Win32 ヘルパーが動作し、トレイの右クリックから再生操作・復元・終了が行えます。"}

X.descriptions["Hardware decoding"]="Select how compressed video streams are decoded by your GPU or CPU."
X.setting_guidance["Hardware decoding"]="Automatic (safe) chooses a verified zero-copy GPU decoder (typically D3D11VA on Windows) with automatic CPU fallback. Copy-back modes (D3D11/NVDEC/Vulkan copy-back) transfer frames through system RAM so custom video filters and all GLSL shaders work reliably. Check System > Active decoder during video playback to verify active GPU acceleration. Reopen or seek media if a decoder switch requires stream reinitialization."
X.japanese_help["Hardware decoding"]={"映像の復号に使用する GPU ハードウェア方式またはソフトウェア復号を選択します。","Automatic (safe) は安全な GPU 復号を優先し、非対応時は CPU に切り替えます。copy-back 方式はカスタムフィルターやシェーダーとの互換性に優れます。実際の動作状態は「情報 > ハードウェア復号」で確認できます。"}

X.descriptions["Active decoder"]="Displays the hardware or software video decoder currently active for the loaded video."
X.setting_guidance["Active decoder"]="Software (CPU) during video playback means hardware decoding is disabled or the current codec/profile is not accelerated by your GPU."
X.japanese_help["Active decoder"]={"現在再生中の映像で実際に動作している GPU / CPU デコーダーを表示します。","Software (CPU) と表示される場合は、設定が無効か現在の映像形式が GPU 復号の対象外です。"}

X.descriptions["Configured decoder"]="Displays the requested hardware decoding mode currently configured in Video settings."
X.setting_guidance["Configured decoder"]="Compare this with Active decoder below it when diagnosing GPU acceleration."
X.japanese_help["Configured decoder"]={"映像設定で現在指定されている復号モードを表示します。","下の「ハードウェア復号（実際の動作状態）」と比較して診断に利用できます。"}

X.descriptions["Playback engine"]="Displays the underlying mpv engine version running KAIRO."
X.setting_guidance["Playback engine"]="Read-only runtime diagnostic. Restart KAIRO after updating external binaries or system PATH."
X.japanese_help["Playback engine"]={"KAIRO を実行している mpv 本体のバージョンを表示します。","参照専用の診断項目です。外部ツールや PATH を更新した場合は KAIRO を再起動してください。"}

X.descriptions["Navigation sounds"]="Play crisp, low-latency UI click feedback sounds when navigating menus."
X.setting_guidance["Navigation sounds"]="Rendered directly in memory via Win32 WinMM with zero background processes and independent of media volume."
X.japanese_help["Navigation sounds"]={"メニュー操作時に軽快な UI 効果音を鳴らします。","バックグラウンドプロセスを使わずメモリ上で直接再生され、メディア音量とは独立しています。"}

X.descriptions["External subtitle autoload"]="Choose how mpv automatically discovers external subtitle files next to your video."
X.setting_guidance["External subtitle autoload"]="Exact matches the video filename; Fuzzy loads subtitles containing the video name. Changing this applies when opening the next media file."
X.japanese_help["External subtitle autoload"]={"動画と同じフォルダにある外部字幕ファイルの自動読込条件を選択します。","Exact は同名ファイルのみ、Fuzzy は動画名を含む字幕を読み込みます。変更は次回ファイルを開く際に適用されます。"}

X.descriptions["Thumbnail position (%)"]="Set the timestamp percentage used for Recent Media and non-library video thumbnails."
X.setting_guidance["Thumbnail position (%)"]="Library video cards automatically sample non-black scene frames across 18%–82% of the video and can be refreshed individually via ⋯ > Regenerate preview."
X.japanese_help["Thumbnail position (%)"]={"再生履歴などライブラリ以外のサムネイル抽出位置（%）を指定します。","ライブラリの動画プレビューは黒画面を避けて本編中盤から自動選出され、「⋯」の「プレビュー再生成」で個別に更新できます。"}

X.descriptions["Preview maximum age (days)"]="Automatically evict unused cached thumbnails older than this many days."
X.setting_guidance["Preview maximum age (days)"]="Set to 0 to disable age-based cleanup while keeping the MB cache size limit active. Media files and custom covers are never deleted."
X.japanese_help["Preview maximum age (days)"]={"指定日数より古い未使用のサムネイルキャッシュを自動整理します。","0 にすると日数による整理を行わず容量上限のみ適用します。元ファイルやカスタムカバーは削除されません。"}

X.descriptions["Interpolation"]="Smooth video motion across display refresh intervals when Video sync is set to display-resample."
X.setting_guidance["Interpolation"]="Has no effect while Video sync is set to audio. Enable display-resample first if you want temporal frame interpolation; leave Off for lowest GPU/RAM usage."
X.japanese_help["Interpolation"]={"映像同期が display-resample のときにディスプレイ更新に合わせてフレーム補間を行います。","映像同期が audio のままでは動作しません。GPU 負荷を抑える場合は OFF のままにしてください。"}

X.descriptions["Interface refresh rate"]="Set the target refresh rate for KAIRO animations and playback controls."
X.setting_guidance["Interface refresh rate"]="Adaptive automatically matches your monitor refresh rate (60–360 Hz) during active motion and idles when static. Never alters video playback FPS."
X.japanese_help["Interface refresh rate"]={"KAIRO のアニメーションと操作パネルの描画更新頻度を設定します。","自動追従（Adaptive）はモニターのリフレッシュレートに合わせ、静止時は省電力待機します。動画自体の FPS は変わりません。"}

X.setting_guidance["Preview size"]="Large shows a 2-column grid in landscape; Medium and Small increase card density; Extra Large highlights a single artwork card at a time."
X.japanese_help["Preview size"]={"ライブラリのカード表示とカバーフローの表示サイズを変更します。","Large は見やすい標準サイズ、Medium / Small は一覧性を高め、Extra Large は1作品を大きく表示します。リスト表示と詳細表示には影響しません。"}

X.descriptions["Music browsing"]="Choose whether Music in the Library groups tracks into Albums first or lists individual Tracks."
X.setting_guidance["Music browsing"]="Albums is recommended for large collections: click ⋯ on an album to Play album or Queue album, or click it to view tracks. You can also toggle Albums / Tracks directly from the Library Music header."
X.japanese_help["Music browsing"]={"ライブラリの「音楽」で最初にアルバム単位で並べるか、個別トラック一覧で並べるかを選択します。","大規模な音楽ライブラリには Albums が最適です。「⋯」からアルバム全体の再生・キュー追加ができ、画面上部からも即座に切り替えられます。"}

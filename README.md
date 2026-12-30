<p align="center">
  <img src="assets/logo.svg" alt="material-osc logo" width="128">
</p>

# material-osc

A quality-of-life upgrade for mpv that keeps the player lightweight while
making everyday controls easier to reach and nicer to use. material-osc brings
a polished Material-style interface, smooth animated feedback, automatic
directory playlists and much more.

I would say, you should fuck around and find out!

## Showcase

https://github.com/user-attachments/assets/65046da7-7d9e-4492-9e93-47650b8fc484

## Installation

See [INSTALLATION.md](INSTALLATION.md) or grab `material-osc.zip` from the [latest release](https://github.com/brahmkshatriya/material-osc/releases/latest).

<details>
<summary>Nix / NixOS (Flake & Home Manager)</summary>

Try `material-osc` directly without installing:

```bash
nix run github:brahmkshatriya/material-osc -- path/to/video.mp4
```

To install declaratively with **Home Manager**:

```nix
# flake.nix
inputs.material-osc = {
  url = "github:brahmkshatriya/material-osc";
  inputs.nixpkgs.follows = "nixpkgs";
};

# home.nix
programs.mpv = {
  enable = true;
  scripts = [
    inputs.material-osc.packages.${pkgs.stdenv.hostPlatform.system}.default
    pkgs.mpvScripts.thumbfast
  ];
};
```

Or via the flake overlay (`inputs.material-osc.overlays.default`), which exposes `pkgs.mpvScripts.material-osc`.

</details>

## Configuration

material-osc can be customized with a `material-osc.conf` file in mpv's
`script-opts` directory. You can also open file from **Right-click → Customize**.

<details>
<summary>Appearance and controls</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `dpi_scale` | `auto` | `auto` or `0.5`–`4` | Uses the display scale automatically or applies a fixed UI scale. |
| `vidscale` | `no` | `no`, `shrink`, `yes` | Scales the interface with the window height. `shrink` scales it down in windows shorter than `vidscale_reference`, `yes` also scales it up, and `no` keeps a fixed size. |
| `vidscale_reference` | `720` | Pixels, `100` or more | Window height at which the interface is shown at its normal size. |
| `vidscale_min` | `0.35` | `0.1`–`1` | Smallest scale factor `vidscale` can reach. |
| `accent_color` | `"#00bbff"` | Quoted six-digit RGB color, or `system` | The seed color: the seekbar, selections and toggles use it as-is, and the whole palette is derived from it. system follows the Windows accent color, read when mpv starts. |
| `context_menu` | `yes` | `yes`, `no` | Enables the material-osc context menu. When disabled, right-click and menu-key bindings remain available to mpv and other scripts. |
| `tooltip` | `yes` | `yes`, `no` | Enables tooltips for controls. |
| `show_mini_seekbar` | `no` | `yes`, `no` | Keeps a 1dp playback-progress line at the bottom while the main controls are hidden. |
| `show_empty_screen` | `yes` | `yes`, `no` | Shows the material-osc welcome screen when the playlist is empty. Set to `no` to leave the empty player unobstructed. |
| `loading_indicator` | `morph` | `morph`, `spinner` | Chooses the loading indicator shown while buffering. |
| `screenshot_button` | `yes` | `yes`, `no` | Shows or hides the screenshot button in the playback controls. |
| `pip_button` | `yes` | `yes`, `no` | Shows or hides the Picture-in-Picture button in the playback controls. |
| `compact_controls` | `auto` | `auto`, `no` | In small windows, hides the buttons and text that don't fit, starting with the least used, and shortens the chapter name to the room left. |
| `volume_slider` | `vertical` | `vertical`, `horizontal` | Opens the volume slider above the volume button, or beside it to the right. |
| `controls_animation` | `fade` | `fade`, `slide`, `grow` | Fades the controls in and out, slides them in from the window's edges and reveals the seekbar from the pointer, or grows each button from a dot where it sits, with pills stretching out from their outer end. |
| `ontop_button` | `no` | `yes`, `no` | Shows a pin button in the playback controls that toggles always-on-top. It stays highlighted while pinned. |
| `info_button` | `no` | `yes`, `no` | Shows an info button in the playback controls that runs `info_mbtn_left_command`. |
| `info_mbtn_left_command` | `"script-binding stats/display-page-1-toggle"` | Any mpv input command | Command run by the info button. The default toggles the stats overlay. |
| `prev_next_beside_play` | `no` | `yes`, `no` | Shows previous and next in their own pill beside play/pause instead of in the playlist pill. |
| `window_controls` | `auto` | `auto`, `yes`, `no` | Shows window controls automatically for borderless and fullscreen windows, always, or never. |

##### Window controls

With `window_controls=auto`, material-osc provides minimize, maximize/restore,
and close buttons when mpv runs without native window decorations (`border=no`
in `mpv.conf`) or enters fullscreen.

Unless `geometry`/`autofit` is already set in `mpv.conf`, the script starts the
window at 66% of the screen height, with width calculated from the video's
aspect ratio, and disables automatic window resizing between files; see
`force_geometry` and `force_disable_auto_resize` below.

</details>

<details>
<summary>Playback and interaction</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `mouse_timeout` | `2` | Seconds; `0` disables timeout | Controls how long the UI remains visible after pointer activity. |
| `show_on_mouse_move` | `no` | `yes`, `no` | With `yes`, movement anywhere reveals the UI. With `no`, use the bottom edge for playback controls or the top edge for window controls. |
| `keep_controls_on_hover` | `no` | `yes`, `no` | With `yes`, the controls stay up while the pointer rests on them instead of hiding after `mouse_timeout`. |
| `single_click_actions_enabled` | `yes` | `yes`, `no` | Enables single-click play/pause and left/right edge seeking. Double-click fullscreen remains available when disabled. |
| `resume_notice` | `yes` | `yes`, `no` | When mpv resumes a file from a saved position (`quit-watch-later`), shows "Resumed at …" with a Start over button for a few seconds. |
| `drag_border` | `16` | Pixels; `0` disables the band | Width of the band along the window edges that drags the window, also over controls. Elsewhere the window drags from empty space and the video, but not from buttons, sliders or open menus. |
| `seeking_zone_percentage` | `15` | `0`–`50` | Sets each fast-seek zone's width as a percentage of the window. |
| `seek_step_seconds` | `5` | Seconds; minimum `1` | Sets how far edge clicks and edge scrolling seek backward or forward. |
| `precise_seek` | `no` | `yes`, `no` | Enables precise seeking: pull up while dragging the seekbar. See [Precise seeking](#precise-seeking). |
| `precise_seek_span` | `30` | Seconds; minimum `1` | Sets how many seconds the full seekbar width covers while seeking precisely. |
| `precise_seek_step` | `2` | Seconds | Sets how far each horizontal scroll or swipe step seeks while seeking precisely. |
| `precise_seek_threshold` | `40` | Pixels; minimum `8` | Sets how far up the pointer must move while dragging the seekbar to start precise seeking. |
| `precise_seek_invert_swipe` | `no` | `yes`, `no` | Reverses the direction of horizontal scrolling and swiping while seeking precisely. |
| `precise_strip` | `yes` | `yes`, `no` | Shows a filmstrip of thumbnails below the seekbar while seeking precisely. |
| `precise_strip_height` | `96` | Pixels, `40`–`240` | Sets the filmstrip height. |
| `live_edge_offset_seconds` | `2` | Non-negative seconds or `-1` | After a live stream resumes from pausing or buffering, seeks this far behind the live edge. Set to `-1` to disable automatic catch-up. |
| `temporary_speed` | `2` | Playback rate greater than `0` | Sets the speed used while the `hold-double-speed` binding, or the right edge of the video with `edge_hold_speed`, is held. |
| `edge_hold_speed` | `yes` | `yes`, `no` | With `yes`, plays at `temporary_speed` while the right edge of the video is held; a click still seeks. With `no`, the right edge only seeks, like the left. |
| `show_remaining_time` | `no` | `yes`, `no` | Shows remaining time instead of elapsed time by default. The time display remains clickable to toggle modes. |
| `adjust_time_with_speed` | `yes` | `yes`, `no` | Adjusts elapsed, remaining, and total displayed time for the current playback speed. |
| `adjust_subtitle_position` | `yes` | `yes`, `no` | Moves bottom-aligned subtitles above the OSC while it is visible. Set to `no` to preserve mpv's configured `sub-pos`. |
| `max_volume_percentage` | `0` | `0`, or a percentage; minimum `100` | Sets mpv's upper volume limit and the OSC volume range. `0` keeps mpv's configured `volume-max` (130 unless set in `mpv.conf`). |
| `guessit` | `yes` | `yes`, `no` | Cleans up local filenames into titles with Python's `guessit` when it is installed. See [Optional media-title parsing](#optional-media-title-parsing). |

</details>

<details>
<summary>Intro and outro chapter skipping</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `skip_intro_outro_chapters` | `ask` | `yes`, `no`, `ask` | Controls detected local-media intro and outro chapters. |
| `skip_intro_detection_texts` | `intro,introduction,opening,op,opening theme` | Comma-separated text | Chapter-title text detected as an intro. |
| `skip_outro_detection_texts` | `outro,ending,end credits,credits,closing,ed` | Comma-separated text | Chapter-title text detected as an outro. |

Detection is case-insensitive. Each entry matches an exact chapter title or a
title prefix followed by whitespace, a colon, a hyphen, an en dash, or an em
dash. An empty list disables detection for that chapter type.

</details>

<details>
<summary>mpv behavior</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `force_hwdec` | `no` | `yes`, `no` | With `no`, preserves mpv's configured `hwdec` value. Set to `yes` to opt into `hwdec=auto`; this may be unstable with some live streams and hybrid-GPU systems. |
| `force_display_resample` | `auto` | `auto`, `yes`, `no` | With `auto`, sets `video-sync=display-resample` unless you've already configured `video-sync` in `mpv.conf`. `yes` always sets it; `no` never does, always preserving mpv's configured value. |
| `force_force_window` | `auto` | `auto`, `yes`, `no` | With `auto`, sets `force-window=yes` (keeping an mpv window open even before a file is loaded) unless you've already configured `force-window` in `mpv.conf`. `yes` always sets it; `no` never does. |
| `force_geometry` | `auto` | `auto`, `yes`, `no` | With `auto`, applies material-osc's 66%-of-screen-height default window size unless you've already configured `geometry`/`autofit` in `mpv.conf`. `yes` always applies it; `no` never does. |
| `force_disable_auto_resize` | `auto` | `auto`, `yes`, `no` | With `auto`, sets `auto-window-resize=no` (keeping the window size when the next file has a different size or aspect ratio) unless you've already configured `geometry`/`autofit` in `mpv.conf`. `yes` always sets it; `no` never does, preserving mpv's configured `auto-window-resize`. |

</details>

<details>
<summary>Playlist</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `directory_playlist` | `yes` | `yes`, `no` | Adds nearby video and audio files when opening a local file, unless a multi-item playlist already exists. |
| `directory_playlist_sort` | `name` | `name`, `newest`, `oldest` | Selects how automatically discovered directory entries are ordered. |

</details>

<details>
<summary>YouTube</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `youtube_quality` | `auto` | `auto` or a vertical resolution such as `1080` | Sets the maximum quality used when initially loading YouTube videos. `auto` preserves mpv's configured `ytdl-format`. |

YouTube watch links containing a `list` parameter load the full playlist and
start at the linked video. To keep mpv's single-video behavior, explicitly set
`ytdl-raw-options=no-playlist=` in `mpv.conf`.

</details>

<details>
<summary>SponsorBlock</summary>

| Option | Default | Accepted values | Description |
| --- | --- | --- | --- |
| `sponsorblock_should_use` | `yes` | `yes`, `no` | Enables SponsorBlock loading, skipping, prompts, markers, voting, and submission for YouTube videos. |
| `sponsorblock_auto_skip_categories` | `...` | Comma-separated category IDs | Categories that are skipped automatically. |
| `sponsorblock_ignore_categories` | `...` | Comma-separated category IDs | Categories that are not loaded or acted upon. Ignore takes precedence when a category is also listed for auto-skip. |
| `sponsorblock_multicolored_segments` | `yes` | `yes`, `no` | Colors seekbar segments by category. When disabled, all segments use yellow. |
| `sponsorblock_show_submit` | `yes` | `yes`, `no` | Shows SponsorBlock segment marking, category, and submission controls. |
| `sponsorblock_show_voting` | `yes` | `yes`, `no` | Shows upvote and downvote controls after skipping a submitted SponsorBlock segment. |

SponsorBlock category lists accept `sponsor`, `selfpromo`, `exclusive_access`,
`interaction`, `intro`, `outro`, `preview`, `hook`, `music_offtopic`,
`poi_highlight`, and `filler`. Any supported category absent from both lists
defaults to Ask and shows persistent Skip/Dismiss controls.

SponsorBlock skip prompts are rendered beside the playlist and media title.
Their active skip button remains available after the rest of the controller
fades. Voting and Undo appear in the same inline row after a skip, while marking
and submission controls appear in the bottom-right control row. These actions
are also exposed as script bindings:

```conf
g script-binding material_osc/sponsorblock-set-segment
G script-binding material_osc/sponsorblock-submit-segment
h script-binding material_osc/sponsorblock-upvote
H script-binding material_osc/sponsorblock-downvote
```

</details>

### Video crop and aspect override

Open **Settings → Crop** for display modes and centered crop presets. The
aspect-ratio button in the Crop header opens fixed display-aspect overrides
such as 16:9, 21:9, and 4:3. Aspect overrides stretch the complete frame
without cropping; choosing a crop preset clears the override.

### Thumbnail previews

Thumbnail previews require [Thumbfast](https://github.com/po5/thumbfast). Install
`thumbfast.lua` in mpv's `scripts` directory alongside material-osc. Thumbnail
behavior, including support for network media, is configured through Thumbfast:

```conf
# script-opts/thumbfast.conf
network=yes
```

### Precise seeking

With `precise_seek=yes`, pull up while dragging the seekbar to seek
precisely. The seekbar then covers `precise_seek_span` seconds around the
current position and the video shows the exact frame as you drag. Precise
seeking stays open after you let go:

- Drag on the video to scrub finely, or click to finish there
- Scroll or swipe horizontally to step `precise_seek_step` seconds, and
  vertically (or use <kbd>Left</kbd>/<kbd>Right</kbd>) to step single frames
- Press <kbd>Enter</kbd> or the close button to keep the position, or
  <kbd>Esc</kbd> to return to where you started

A filmstrip of thumbnails replaces the control row for local files. Drag it
like film or click a thumbnail to jump there. Thumbnails are generated with
`ffmpeg` when it is installed and with mpv otherwise.

### Customizing the context menu

**Right-click → Customize** opens `material-osc.conf` and
`material-osc-menu.conf` from mpv's `script-opts` directory. The menu file is
created with the default menu and changes apply the next time the menu opens.
Customize itself is always the last item.

```conf
Screenshot | photo_camera | screenshot
Audio | volume_up
Audio > Mute | | cycle mute #@state=(mute and 'checked')
Audio > -
Audio > Tracks | | #@tracks/audio
-
Save | star | @add-bookmark
@keybindings
```

Each line is `Title | icon | command`. The icon is the name of any
[Material Symbol](https://fonts.google.com/icons) and can be left empty. ` > `
nests submenus and `-` adds a separator. A key bound to the same command is shown
next to the item. Menus that don't fit the window get arrows to page through them.

`@` items are material-osc's own actions, which change with the media:
`@copy-subtitle`, `@copy-timestamp`, `@copy-media`, `@ab-loop`, `@add-bookmark`,
`@media-information`, `@open-media` and `@keybindings`. They can be renamed or get
another icon, like `Save` above.

`#@` tags make an entry dynamic:

| Tag | Effect |
| --- | --- |
| `#@tracks`, `#@tracks/video`, `#@tracks/audio`, `#@tracks/sub`, `#@tracks/sub-secondary` | Lists the tracks |
| `#@chapters`, `#@editions`, `#@playlist`, `#@audio-devices`, `#@profiles` | Lists the chapters, editions, playlist entries, audio devices or profiles |
| `#@state=<expression>` | A Lua expression returning `checked`, `disabled` or `hidden` (comma separated). Names read mpv properties (`pause`, `idle_active`, `p["sub-visibility"]`) |
| `#@<anything else>` | A slot other scripts can fill |

Scripts wait for the `menu-ready <client>` broadcast and fill a slot with
`script-message-to <client> update <tag> <json>`, where the JSON is an item such
as `{"title": "Label\tHint", "cmd": "...", "type": "submenu", "submenu": [...]}`.
`script-message-to <client> get <tag> <client-name>` replies with the current
item as `menu-get-reply`.

### Optional media-title parsing

If the Python [`guessit`](https://github.com/guessit-io/guessit) package is
installed, material-osc automatically uses it to clean local movie and episode
filenames. When `guessit` is unavailable, mpv's normal media title is used with
no additional setup or error message. Explicit `force-media-title` values are
always preserved. The lookup runs in the background, so files start playing
right away and the cleaned title appears a moment later. Set `guessit=no` to
skip it entirely.

## Building

The repository keeps the complete Material Symbols Rounded TTF for development.
Release builds keep every icon, since the context menu can use any of them.
The generated archive places renamed fonts under `fonts/` and the minified,
bundled Lua script under `scripts/`. The brand mark is implemented as a bundled
ASS drawing, so the archive is ready to extract into the mpv configuration
directory.

```bash
python -m venv .venv
.venv/bin/pip install -r requirements-build.txt
.venv/bin/python bundle.py 1.0.0
```

# Snowdrift

Snow falls over the Mac desktop, settles on the tops of windows, wraps around their rounded corners,
and falls off when a window moves or closes. Bobert, a small fellow in a green knit hat, walks along
the tops of windows and shovels the deep snow off them. Snowdrift lives in the menu bar (snowflake
icon) and has no Dock icon.

![Snow piles up on windows while Bobert shovels. He gets picked up and tossed onto another window, then a dragged window shakes its snow off.](docs/demo.gif)

<sub>Rendered by `Tools/demo.sh`: the app's own snow and Bobert, running over a made-up desktop.</sub>

Inspired by [a Reddit post](https://www.reddit.com/r/ClaudeAI/comments/1yg5n37/reddit_asked_for_a_little_guy_who_shovels_the/)
about Snowpane, a Windows app with a little guy who shovels the snow off your windows. Snowdrift is
its own take for the Mac, with its own code, art and character.

## Requirements

- macOS 14 or later.
- Xcode, or just Apple's free command line tools: `xcode-select --install`. Nothing else is
  downloaded and there are no third-party dependencies.
- Built and tested on macOS 27 with Swift 6.4. Older systems and compilers are untested.
- Snow wraps window corners with the 17 point radius macOS 27 uses. On earlier versions, whose
  windows have smaller corners, the wrap sits slightly off at the corners.

## Install

```
git clone https://github.com/jadoueida/snowdrift.git
cd snowdrift
./install.sh
```

Builds the app, signs it for your Mac, puts it in /Applications (replacing an older Snowdrift there)
and opens it. Building it yourself means macOS opens it without any warning; a copy downloaded
already built would be blocked, because it is not signed with an Apple Developer ID.

To uninstall: turn off Open at Login if it is on, quit Snowdrift from its menu, and move
/Applications/Snowdrift.app to the Trash. Its settings are in
~/Library/Containers/local.snowdrift.app, which can go too.

## Menu

- About Snowdrift.
- Let It Snow: start or stop the snowfall. When stopped, settled snow melts away and drawing stops.
- Snowfall: Light, Medium or Heavy.
- Snow Along the Bottom: a drift along the bottom of each screen.
- Bobert the Shoveler: show or hide Bobert. He lives on the main screen.
- Hide from Screenshots: keeps the snow out of screenshots and screen sharing (tested against
  ScreenCaptureKit, which macOS screenshots and modern screen sharing use).
- Show Over Full-Screen Apps.
- Shake Off All Snow.
- Open at Login: off until you turn it on. Only available for the copy in /Applications.
- Quit Snowdrift.

## Bobert

- Shovels drifts deeper than 4 points down to a thin 2 point layer, so window tops stay white, and
  throws each shovelful off the front of the window.
- Gets around by jumping gaps, hopping down off corners and climbing the visible sides of taller
  windows. If he ends up on the ground with no way back up, he walks off the side of the screen and
  drops back in from the top over a snowy window. He needs some room above a window top, so he does
  not stand on windows that reach the menu bar.
- Rides along when you drag the window he is standing on, and falls when it closes or moves away.
- Pick him up with the mouse: his legs kick while he dangles. Let go to drop him, or fling him.
  Clicks right next to him still reach the window underneath, and picking him up never takes focus
  from the app you are using.
- With the snow off he sits down and falls asleep, and drawing stops until something happens.
- Drawn in code as pixel art, like the app icon. The app contains no image files apart from the
  icon, which `Tools/icon.sh` draws.

## Security

- App Sandbox with no other entitlements: no network, no file access outside its own container,
  no camera, microphone, contacts or location.
- Links only Apple system frameworks.
- Reads only each window's position, size, layer, owning process and opacity, to know where snow
  lands. Never window titles or contents, and it needs no Screen Recording or Accessibility
  permission.
- Reads the mouse only from clicks on Bobert (no global mouse monitoring).
- The snow overlay ignores the mouse and never takes focus. The only window that takes clicks is a
  small panel exactly over Bobert, which cannot become key and does not activate the app. Only the
  About window and an error message about Open at Login bring Snowdrift to the front.
- Settings live in its sandbox container. No launch agent or helper. The only login item is the one
  Open at Login adds when you turn it on, through macOS's own login items (System Settings, General,
  Login Items).
- Ad-hoc signed with the hardened runtime. Fine for your own Mac; giving it to others would need a
  Developer ID signature and notarization.

## Behaviour notes

- Windows are treated as having 17 point corners, measured on macOS 27. Apps that draw their own
  window frame (some Electron apps, games) may have different corners.
- A bare window top gains its first layer of snow several times faster than normal, so snow shows
  within seconds (about 8 seconds to a 2 point layer at Medium, 33 at Light). After that, and on a
  path Bobert has shoveled, snow builds at the normal rate.
- Several windows disappearing at once (a Space switch, a hidden app) keeps their snow for later
  instead of dropping it.
- Runs at 30 frames per second on battery or in Low Power Mode, 60 otherwise, and stops drawing
  while the screen sleeps, or when the snow is off and melted and Bobert is asleep.

## Development

- `./build.sh` builds the app into build/Snowdrift.app (install.sh moves it to /Applications).
- `./build.sh --dev` builds "Snowdrift Dev" into build/dev/Snowdrift.app, with its own bundle id
  (local.snowdrift.dev) and settings. Only that copy has the test flags: `--debug` prints counts,
  pile geometry and what Bobert is doing once a second and logs presses on Bobert; `--seconds N` quits
  after N seconds; `-depositBoost N` (1 to 50) makes snow build up faster. Quit the installed app
  before running it, so the two overlays do not stack.
- Any setting can also be given for one run as an argument, as in any Mac app: `-intensity 2`,
  `-showBobert NO`, `-groundSnow NO`.
- `Tools/icon.sh [preview.png]` draws the app icon and writes Resources/AppIcon.icns.
- `MODE=gif SCALE=1 Tools/demo.sh <folder>` renders the README animation offscreen: the real
  simulation and Bobert over a made-up desktop, with a scripted pick-up, toss and window drag.
  `MODE=mp4 SCALE=2` makes a 1600x900 video of the same, `MODE=still` a single frame.
- `MODE=video Tools/video.sh <folder>` renders a realistic demo video: the real simulation on a
  full-size screen (1512x982 points) with made-up dark mode windows, recording a 720x450 region at
  2x (1440x900) with a scripted pick-up, throw and window drag. `MODE=still` renders one frame of it
  plus phone-size previews.
- `Tools/livetest.sh <folder>` runs the development copy with fast snow next to three test windows
  for about 25 seconds and captures only those windows. Needs Screen Recording for the terminal.
- `Tools/snapshot.sh <folder>` renders the real simulation over made-up windows offscreen and writes
  PNGs. No permissions needed. Modes, set as environment variables:
  - `GALLERY=1`: every pose of Bobert, magnified and at real size on light and dark backgrounds.
  - `BOBERT=1`: Bobert at work, with a few frames and a summary of what he did. `MINUTES`, `INTENSITY`
    (0 to 2) and `BOOST` adjust the run.
  - `BOBERT_FUZZ=1`: moves, resizes, closes, opens and reorders windows under him, switches Spaces,
    and carries and throws him, checking every frame that he never stands on nothing. Exits 2 on a
    problem.
  - `TALL=1`: Bobert dropped on the ground under a window too tall to climb, then under one he can
    climb. He must get back on top both times without the watchdog stepping in.
  - `RIDE=1`: 30 ordinary drags of the window he stands on. He must ride along every time.
  - `SNOW_TIMING=1`: time until window tops show 1, 2 and 3 points of snow, with and without the fast
    first layer.
  - `THIN=1`: what the first layer looks like, at Medium after 10 and 30 seconds and Heavy after 3
    and 6.
  - `LONG_RUN=1`: an hour of medium snow over eight windows: how full piles get, how often corners
    slide.

## License

MIT. See [LICENSE](LICENSE).

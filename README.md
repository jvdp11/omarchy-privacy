![Privacy Dots for Omarchy](assets/readme-banner.svg)

[Install](#install) · [Bar controls](#using-it) · [Settings](#settings) · [Detection coverage](#what-it-can-see) · [Privacy](#privacy)

**See detected microphone, camera, and screen activity in your Omarchy bar.**
An **orange** dot is your microphone, **green** is your camera, and **blue**
is your screen. Click the dots to see which apps are active, for how long,
and what they’ve used over the last seven days.

<img src="preview.png" alt="Privacy Dots panel with camera active, Firefox's microphone stream muted, and a recording in progress; below are today's totals, weekly charts and app history" width="380">

*The activity panel, shown with synthetic activity.*

## Features

- **Subtle in the bar.** When the camera or microphone turns on, its icon shows
  for a few seconds, then shrinks to a dot. A muted microphone is a ring. With
  nothing in use there's only a faint grey ring (or nothing, if you prefer).
- **Which app.** Hover the dots: `Camera: Firefox` / `Microphone: Discord`.
- **Which site.** A session keeps the title of the app's window when it started,
  so a browser shows the page: `Zen Browser · Weekly call`. You can turn this off.
- **Who sees your screen.** Sharing your screen in a call, a screen recording,
  or a gliff remote desktop session (Omarchy's), with the machine it streams to:
  `Screen: gliff from 192.0.2.10`. A capture of a single moment is a screenshot,
  counted under *Today*.
- **Outside your session.** Root or another user recording from the microphone,
  or opening the camera, shows in red, with a notification you can't turn off.
- **New apps.** A notification the first time an app uses the camera, the
  microphone or the screen. A new screen-share session still gets a notice
  when first-use notifications are disabled, without a duplicate first-use notice.
- **Device status.** The panel distinguishes detected activity, a muted microphone
  stream, no detected activity, and unavailable monitoring. The bar shows `!`
  when the watcher stops reporting or a device probe is unavailable.
- **In use now**, with a live timer: one line per app, camera and microphone
  together, with a button to mute just that app's microphone when its local
  PipeWire stream can be identified. Direct hardware capture cannot be muted
  per app.
- **Today**: total time for the camera, the microphone and, when used, the screen
  with its number of screenshots.
- **Last 7 days**: camera, microphone, and screen time by day, plus weekly
  screenshot count. Hover a bar for the day and the time.
- **Per app**: camera, microphone and screen time, the number of sessions (a call
  with camera and microphone counts once) and when it was last used. The top 5,
  or all of them with a filter.
- **Recent sessions**: when (the time today, *Yesterday*, a weekday this week, a
  date before that), which app and site, how long.
- **One click to mute**: right click the dots, or *Mute microphone* in the panel.
- **Your theme's colours**: its `orange`, `green` and `blue` (or its `magenta`
  or `cyan` when its blue looks like the other two). Every place a colour
  shows, the camera, microphone or screen icon is there too, so it also works if
  you can't tell orange from green.

## Requirements

| Needs | Ships with Omarchy |
|---|---|
| `python3` | yes |
| `pactl` (`pipewire-pulse`) and `pw-dump` (`pipewire`) | yes |
| `wpctl` (`wireplumber`, for toggling the default microphone) | yes |
| `hyprctl` (Hyprland) | yes |
| `notify-send` (notifications) | yes |

Nothing extra to install.

## Install

```bash
omarchy plugin add https://github.com/jvdp11/omarchy-privacy --enable
omarchy bar move jvdp.privacy --before omarchy.network   # optional: next to the status icons
```

## Using it

| | |
|---|---|
| Hover | Which apps use the camera, microphone and screen |
| Left click | The panel |
| Right click | Mute or unmute the microphone |
| Middle click | Omarchy's audio panel |

In the panel, *Filter apps* or *Show all N apps* lets you search activity from the
last 7 days (up to 200 apps). *Recent* follows the filter. With the panel focused,
Enter moves to its controls; Tab moves between controls, or switches panels
when no control is focused. Esc clears or closes the filter first.

From a terminal, through the shell's IPC (`omarchy-shell jvdp.privacy <method>`):

| Method | |
|---|---|
| `status` | What is in use now, as JSON. `monitoring` means there is a fresh watcher packet; `available` reports coverage for each device |
| `toggleMicMute` | Mute or unmute the microphone, like a right click |

## Settings

Open the gear in the panel to control what Privacy Dots remembers and when it notifies you.

<img src="assets/settings.png" alt="Privacy Dots default settings: window titles off, new-app alerts on, and a Clear history button" width="380">

| | |
|---|---|
| Remember the site or window | Keep the window title with each session (off unless you opt in; an existing explicit setting is preserved) |
| Tell me about new apps | A notification the first time an app uses something (on by default) |
| Clear history | Forget every session, click twice to confirm |

They are kept in `$XDG_CONFIG_HOME/omarchy/omarchy-privacy.json`
(`~/.config/omarchy/omarchy-privacy.json` by default). Warnings for screen-share
starts and for use outside your session are always on. A replacement watcher can
repeat a warning about a share that is still active.

In the widget's entry in `~/.config/omarchy/shell.json`:

| Setting | |
|---|---|
| `idle` | `dim` (default): a faint ring when nothing is in use, so the panel is always a click away. `hide`: nothing, like the iPhone |
| `revealSeconds` | How long the icon shows before it becomes a dot (default `3`; `0` = dots only) |

```json
{ "id": "jvdp.privacy", "idle": "hide", "revealSeconds": 5 }
```

## How it works

`bin/privacy-watch --watch` runs in the background and prints a line of JSON
when something changes and about every 25 seconds. It wakes on PipeWire events,
device opens and closes, and Hyprland screen capture events.

- **Microphone:** PipeWire's capture streams (`pactl`). Screen recorders and
  visualisers that record what you *hear* (an output's monitor) don't count,
  nor do paused streams and level meters. And every process that records from
  the sound hardware itself, past PipeWire: the kernel lists it for every user in
  `/proc/asound/card*/pcm*c/sub*/status` (`owner_pid`), so root and other users
  show, with their name. A capture device that isn't a microphone doesn't count:
  the speaker amps' feedback ("Speaker Sense") that `speakersafetyd` records on
  Asahi MacBooks to protect the speakers.
- **Camera:** the processes that hold a `/dev/video*` device open, found in
  `/proc` when inotify reports an open or a close. When PipeWire holds the camera
  (apps that use it through PipeWire, such as browsers via the portal), the apps
  are the streams linked to the camera in `pw-dump`. inotify reports opens by
  anyone; persistent opens that can't be matched to visible handles on that
  device show as *Outside your session*. This is an estimate, not a way to
  identify another user's camera processes.
- **Screen:** Privacy Dots combines Hyprland's `screencast` events with active
  PipeWire portal streams. This can find a portal share already active when the
  watcher starts. Capture events that continue for at least 1.5 seconds count as
  sharing or recording; shorter runs are counted as screenshots. Every 2 seconds
  it also checks for a same-user `gliff-server`. The client comes from
  `SSH_CONNECTION` and is resolved only against `/etc/hosts`, never via reverse DNS.
- **App names:** a helper process is named after its app (a browser's camera
  process shows as the browser), with the name from the app's desktop entry
  where there is one. A process of another user ends in its user, such as
  `Arecord (root)`.
- **Site:** the title of the app's most recently focused window (`hyprctl
  clients`) when the session starts, without the app's own name.
- **Sessions:** each start and stop is written to the history. When the shell
  restarts during a call, the session carries on.

From a terminal:

```bash
bin/privacy-watch                       # what's in use now
bin/privacy-watch stats                 # the history the panel shows, as JSON
bin/privacy-watch clear                 # forget the history
bin/privacy-watch mute "Zen Browser"    # mute that app's microphone, or unmute it
```

An app that keeps the microphone open while doing nothing with it counts as
using it, just like on the iPhone.

## What it can see

It runs as you, without root. A quiet indicator means no activity was detected,
not that the device is guaranteed to be idle. Coverage depends on what Linux,
PipeWire, and Hyprland expose to your session:

- **Seen, with a name:** your apps; root or another user recording from the
  sound hardware when its ALSA capture state is readable; streams through your
  PipeWire; supported screen captures reported by Hyprland.
- **Seen, without a name:** root or another user with the camera open
  (*Outside your session*). Linux doesn't show you their open files.
- **May be missed:** a camera someone else opened before the watcher started,
  non-portal compositor captures whose start events were missed, or capture paths
  the APIs above do not expose. This does not isolate devices or enforce
  permissions, and it cannot reliably see activity concealed by a privileged process.

## Privacy

The plugin does not upload data. History lives in `$XDG_STATE_HOME/omarchy-privacy/`
(`~/.local/state/omarchy-privacy/` by default):

- `sessions.jsonl`: one line per session with the app's name, camera, microphone,
  screen or screenshot, the start and end, and with *Remember the site or window*
  on, the window title. No audio or images. Kept up to 90 days, with an 8 MiB
  journal cap.
- `known.json`: the apps that have used something, for *Tell me about new apps*.
- `open.json`: the sessions in progress, so a restart doesn't cut them.

The folder is readable only by you (`0700`, files `0600`), and older installs are
tightened when the watcher starts. *Clear history* deletes the sessions and the
list of known apps; what is in use at that moment starts again from then. It
works while the watcher runs: the two share a lock, so a clear is never undone by
the watcher writing its state back.

Turning off window titles stops collecting new titles. Use *Clear history* to
remove titles already saved. Names and titles come from other programs, so the
panel shows them as plain text and cuts them to one line. Tooltip and notification
summaries neutralize markup. Names are never used in notification bodies.

## Troubleshooting

- **No dots in the bar.** The widget has to be on the bar: `omarchy bar move
  jvdp.privacy --before omarchy.network`. With `idle` set to `hide`, nothing
  shows until something is in use.
- **The panel is empty.** History only starts when the plugin does; a camera or
  microphone used before that isn't listed.
- **No notifications.** They need a notification daemon and `notify-send`; check
  *Tell me about new apps* in the panel's settings. The warning for use outside
  your session can't be turned off.
- **A camera opened by root or another user shows without a name.** Linux doesn't
  show you their open files; see *What it can see*.

## Remove

```bash
omarchy plugin remove jvdp.privacy
rm -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-privacy"  # optional: delete history
rm -- "${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/omarchy-privacy.json"  # optional: delete settings
```

If you added `idle` or `revealSeconds` to the widget's entry in
`~/.config/omarchy/shell.json`, remove that entry too.

## Develop

Clone the repo anywhere and run the tests from its folder:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests
node --test tests/privacy-model.test.js
omarchy plugin validate .
```

They run offline in temporary folders: no devices, no notifications, nothing in
your own history.

## License

MIT, see [LICENSE](LICENSE).

<div align="center">
<a href="https://github.com/SwarzKalman/LightsOut/releases/"><img src="https://github.com/user-attachments/assets/2007db73-5485-4296-9205-e9626ff3ac81" width="128" height="165" alt="LightsOut Plus" align="center"/></a>

<h1>LightsOut Plus</h1>
<h3>Turn off your MacBook screen or any monitor</h3>
<p><b>Forever free</b> menubar utility to disable any monitor with a simple button press - No more cable fidgeting or using bloated apps!</p>
<a href="https://github.com/SwarzKalman/LightsOut/releases/latest/download/LightsOutPlus.dmg"><img src="https://user-images.githubusercontent.com/37590873/219133640-8b7a0179-20a7-4e02-8887-fbbd2eaad64b.png" width="180" alt="Download for macOS"/></a><br/>
<b>The <a href="https://github.com/SwarzKalman/LightsOut/releases/">latest app version</a> requires macOS 13.5 or later.</b><br/>
LightsOut Plus lives in the menu bar: click its icon there, or open the app again to show the panel.
</div>
<hr>
<div align="center">
  <h4>Well they do say a picture is worth a thousand words, and in this case leaves little room for more storytelling:</h4>
  <img src="docs/images/panel.png" width="380" alt="The panel of LightsOut Plus: the built-in display is disabled, the external one is on" align="center"/>
</div>

<hr>

> [!TIP]
> **All screens black?** Press <kbd>⌃ Control</kbd> + <kbd>⌥ Option</kbd> + <kbd>⌘ Command</kbd> + <kbd>L</kbd> to turn every display back on. If they are still black after a few seconds, press it again: this restarts the external monitors. It works even if you cannot see anything, as long as LightsOut Plus is running.

## What's new compared to LightsOut

LightsOut Plus is a modified version of [LightsOut](https://github.com/AlonX2/LightsOut) by [AlonX2](https://github.com/AlonX2), who no longer maintains the original and encouraged forks. These were added to the original 1.1.0:

**Never get stuck with a black screen**
- **Emergency shortcut:** ⌃⌥⌘L turns on all displays. If they are on already, it restarts the external monitors to get back a lost signal.
- **Keep one display on:** the last display that is on cannot be turned off. Optional, on by default.
- **Built-in display comes back:** it turns on by itself when you unplug the last external monitor.
- **Built-in display after sleep:** a disconnected built-in display turns on after sleep and stays on until you turn it off, otherwise an external monitor may stay black. A blacked out one stays dark. If a dock connects its monitor again after sleep, it is on for about half a minute before it goes dark again.
- **No changes right after waking up:** displays are only turned off about 15 seconds later, until then they are shown as pending. Changing them earlier can take the signal of a monitor behind a dock.
- **Disconnected displays are not lost:** you can turn them back on even after a crash or force quit.
- **Displays turned off by another app** are listed too, so you can turn them on. (Apple silicon only)

**More convenient**
- **Built-in off on reconnect:** if unplugging turned the built-in display on, it goes off again when a monitor is connected. Optional, on by default.
- **Mirror to a display:** the icon next to an external display shows the picture of the built-in display on it. It ends when you quit the app.
- **Always black out:** darken displays instead of disconnecting them, without holding Shift. Optional, off by default. (Blacking out was called mirror-based disable in the original.)
- **Remember displays that are off:** displays that are off when you quit the app or restart the Mac are turned off again about 15 seconds after the app starts. At least one display always stays on. Optional, off by default. Use it with *Launch at Login* to keep them off after a restart.
- **Command line:** turn displays on and off from the Terminal, scripts or the Shortcuts app, see [below](#command-line).
- **Automatic refresh:** the list follows when you plug or unplug a monitor. A monitor that is unplugged while it is off disappears from the list, if it has been off for at least a minute. (The latter on Apple silicon only)
- **Launch at Login** can be changed any time in the right-click menu.

**Fixes**
- The update window should no longer open behind other windows, which made the app look frozen.
- A display stays in the list if turning it on fails.
- A blacked out display turns on if the display it depends on is unplugged, and it stays dark if macOS resets the colors. The list always shows what is really happening.

### Credits

Many of these are based on ideas from the community of the original project:

| Change | Based on |
|---|---|
| Keep one display on | [#16](https://github.com/AlonX2/LightsOut/pull/16) by [@PellegrinoPiccolo](https://github.com/PellegrinoPiccolo) |
| Built-in display comes back, and goes off on reconnect | [#18](https://github.com/AlonX2/LightsOut/pull/18) by [@Drall15](https://github.com/Drall15) |
| Automatic refresh | [#19](https://github.com/AlonX2/LightsOut/pull/19) by [@seapancakes1](https://github.com/seapancakes1) |
| Remembered displays, Launch at Login in the menu | [#20](https://github.com/AlonX2/LightsOut/pull/20) by [@de4me](https://github.com/de4me) |
| Emergency shortcut | [#11](https://github.com/AlonX2/LightsOut/issues/11) |
| Always black out | [#15](https://github.com/AlonX2/LightsOut/issues/15) |
| Update window fix | [#9](https://github.com/AlonX2/LightsOut/issues/9) |
| Displays turned off by another app | the forks of [@vojta-horanek](https://github.com/vojta-horanek/LightsOut) and [@time-hxh](https://github.com/time-hxh/LightsOut) |
| Unplugged displays disappear | the fork of [@findingpatterns](https://github.com/findingpatterns/LightsOut) |
| Remember displays that are off, command line | the fork of [@thuanpham582002](https://github.com/thuanpham582002/LightsOut) |

## Command line

The app contains the `lightsout` command. To use it from anywhere, link it once:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/LightsOut Plus.app/Contents/Resources/lightsout" /usr/local/bin/lightsout
```

| Command | What it does |
|---|---|
| `lightsout list` | Shows the displays and their state, with `--json` for scripts |
| `lightsout off builtin` | Turns off the display of the MacBook |
| `lightsout off benq --black-out` | Darkens a display instead of disconnecting it |
| `lightsout off external` | Turns off every external display |
| `lightsout on all` | Turns on every display |
| `lightsout toggle 2` | Turns the display with the ID 2 off or on |
| `lightsout reset` | Same as ⌃⌥⌘L: turns on every display, or restarts the external ones if all of them are on already |

A display can be `builtin`, `external`, an ID, a name or a part of the name. The exit code is 0 if it worked, 1 if it did not, and 2 if the command is wrong. The displays only stay off while LightsOut Plus is running, so the command starts it if necessary. Nothing can be changed while the screens are asleep.

In the **Shortcuts** app, add the *Run Shell Script* action with a command like `/usr/local/bin/lightsout toggle builtin`. You can then run it from the menu bar, or with a keyboard shortcut of your own.

## Development

Open `LightsOut.xcodeproj` in Xcode, select your own team under *Signing & Capabilities*, and run the `LightsOut` scheme.

Run the tests with <kbd>⌘U</kbd> in Xcode, or with `xcodebuild test -project LightsOut.xcodeproj -scheme LightsOut -destination 'platform=macOS'`. They use a simulated Mac, so your own displays are not touched.

`scripts/release.sh` builds the disk image for a release, its first lines tell what it needs.

## License

[MIT](LICENSE), Copyright (c) 2024 AlonX2. The licenses of the bundled libraries (Sparkle and LaunchAtLogin) are in [Licenses.txt](LightsOut/Licenses.txt), which is also included in the app.

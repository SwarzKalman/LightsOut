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
  <img src="https://github.com/user-attachments/assets/29cd8438-68cd-449e-bbaa-12b2e6458c51" alt="Very cool screenshot" align="center"/>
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
- **Disconnected displays are remembered:** you can turn them back on even after a crash or force quit.

**More convenient**
- **Built-in off on reconnect:** if unplugging turned the built-in display on, it goes off again when a monitor is connected. Optional, on by default.
- **Mirror to a display:** the icon next to an external display shows the picture of the built-in display on it. It ends when you quit the app.
- **Always black out:** darken displays instead of disconnecting them, without holding Shift. Optional, off by default. (Blacking out was called mirror-based disable in the original.)
- **Automatic refresh:** the list follows when you plug or unplug a monitor.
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

## Development

Run the tests with <kbd>⌘U</kbd> in Xcode, or with `xcodebuild test -project LightsOut.xcodeproj -scheme LightsOut -destination 'platform=macOS'`. They use a simulated Mac, so your own displays are not touched.

## License

[MIT](LICENSE), Copyright (c) 2024 AlonX2. The licenses of the bundled libraries (Sparkle and LaunchAtLogin) are in [Licenses.txt](LightsOut/Licenses.txt), which is also included in the app.

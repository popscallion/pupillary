# pupillary

Brightness per power source for a MacBook, with a cap on battery.

- Each power source keeps the last brightness used on it; plugging in or unplugging switches to that source's level.
- On battery, above the cap, a small pill at the top of the screen shows the time left on battery. Its colored part
  grows, green to amber to red, the further above the cap you are and the shorter the battery is. After a few minutes
  above the cap the screen fades smoothly back to the cap; the pause button pins the brightness until you plug in.
  Bring it to the cap yourself and the pill turns green and fades away. The battery level it keeps is never above the
  cap.

Why it works this way: [`DESIGN.md`](DESIGN.md). Built on [stroma](https://github.com/popscallion/stroma), which Swift
Package Manager fetches when it builds. How this is shared: [`PROPAGULE.md`](PROPAGULE.md).

## Install

```bash
PUPILLARY_LABEL=com.example.pupillary bash install.sh
```

On the Mac itself; it needs Xcode or the Command Line Tools for `swift build`. `PUPILLARY_LABEL` names the LaunchAgent: use a reverse-DNS label of your own. The same command with
`--uninstall` removes it.
Log: `~/Library/Logs/pupillary.log` (or `PUPILLARY_LOG`).

## Settings

`~/.config/brightness-by-power-settings.json` (yours; the helper never writes it, and reads it every minute) may hold:

| Key | Default | Meaning |
|---|---|---|
| `cap` | 0.5 | the battery cap, on macOS's brightness scale (0 to 1; the keys step by 1/16) |
| `strictnessMinutes` | 3 | how long full brightness lasts before the fade, with a full battery at rest |
| `refillFactor` | 3 | a spent budget refills in this many times the strictness |
| `fadeSeconds` | 120 | how long the fade takes from full to the cap |
| `holdSeconds` | 30 | how long a raise during the fade is respected, at the smallest cue |
| `graceExcess` | 0.1 | the grace zone: above the cap by less than this share of the way to full (in screen power), no pill stays and the screen dims back quietly (about one key step, whatever the battery; 0 turns it off) |
| `screenWattsAtFull`, `screenGamma` | 6.56, 2.2 | the screen's power: `screenWattsAtFull × level^screenGamma` above its dimmest |
| `screenContentFactor` | 1 | scales a screen curve measured with other than worst-case content |
| `restWattsDefault` | 5 W less the screen at the cap | the rest of the Mac's usual draw, until the helper has learned it (a week of use) |

The helper keeps its own state in `brightness-by-power.json` and the idle draw it has learned in
`brightness-by-power-idle.json`.

The screen defaults were measured on a 13-inch MacBook Air M4 (Mac16,12). On any other Mac run the calibration.

## Calibration

```bash
~/.local/bin/pupillary calibrate
```

On the charger, about 18 minutes, with the Mac left alone: it covers the screen with white, steps through brightness
levels, then checks black, and writes `~/.config/brightness-by-power-calibration.json` (which wins over the settings).
It prints how much content matters on this panel.

## How the cue is worked out

`cue = min(1, e·√s)`: `e` is how far above the cap the screen's power is (0 at the cap, 1 at full); `s` is how long a
full battery would last at rest at the cap divided by how long it lasts now. The details and the reasons are in
`DESIGN.md`; the rule itself, with its tests, is `Sources/PowerPolicy/Policy.swift` (`swift test`).

It uses DisplayServices, a private Apple framework (the one the brightness keys use), to read and set brightness.

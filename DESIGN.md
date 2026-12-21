# pupillary: design and reasons

What the helper does and why, kept with the code so the module can stand on its own. `README.md` is how to install and
configure it; this is the reasoning.

## The job: training, not accounting

The banner is feedback meant to change a habit: keep the brightness at or below the battery cap, and dim by hand before
the banner ever shows. Every choice below is judged by that. A good cue is consistent (the same key press always shows
at least the same), immediate (it moves on the key press, not after a timer), and stronger when battery is scarce
(the Mac working hard, or little charge left), never weaker.

That rules out showing the physical cost. On the reference Mac, with a cap of 0.5, one key step over it costs about 36 minutes of
battery at rest with a full battery, but only about 2 minutes during a heavy build, because the battery runs out soon
anyway. Minutes, shares of the drain and percentages all go quiet exactly when the habit matters most.

## The cue

    e   = (screen power now − at the cap) ÷ (at full − at the cap)            how far above the cap, 0…1
    s   = hours a full battery lasts in ordinary use at the cap ÷ hours left now with the screen at the cap   (≥ 1)
    cue = min(1, e · √s)

- **e** depends only on the brightness and the cap, so a key press always shows at least the same.
- **s** rises both under load and with little charge left. It is worked out with the screen at the cap, so it measures
  the battery and the load, not the brightness `e` already counts. Its reference is the Mac's ordinary use (the
  median draw of the last week), so an ordinary day with a full battery reads 1 and full brightness then lasts exactly
  the strictness; only heavier-than-usual work or a low battery raises it. A reference at idle made any real work read
  about twice as scarce. (The pill's time is at the current level.)
- **√s** amplifies without saturating at one key step: on the reference Mac, with a cap of 0.5, one step over reads about 8% at rest, about
  20% when battery is short, while the top steps still look different.
- **min(1, …)** was preferred to the smoother `1 − (1 − e)^√s`, which never saturates; the simpler form was chosen.
- The reference uses the battery's full capacity as it is today, read live, so it follows wear by itself.

## What the user sees

- On the charger: nothing. At or below the cap, nothing stays; a brightness change made by hand shows the pill for
  1.5 s, with the time left at the new level, then it fades away. A pill that answers the person's own press is
  feedback; one that appears on its own is an interruption, so changes the person did not make show nothing.
- Just above the cap, in the grace zone (below): the same 1.5 s pill after a press, and nothing else.
- Above the cap, over any app including full-screen ones (the helper becomes a background app before it makes its
  windows; made after, they cannot join another app's full-screen space): a pill of one fixed size (it never reflows) at the top center of the screen. Its text is the time left
  on battery. Its frosted background is what is kept; a colored part from the right is what brightness is using up,
  as wide as the cue and colored along green, amber, red by it. The worst case is a solid red pill. No cost figure and
  no "dimming" word: both were noise and made people anxious.
- The pill shows no figure for the budget or the fade: small notes for both (budget left, light still to take off, a
  hold's seconds) helped while tuning and were then removed as noise. The log records each.
- A pause button pins the brightness until the Mac is plugged in; while pinned it shows a pin, and the cue keeps showing.
- Back at the cap, the pill fades out like any other. A green fade-out for dimming to the cap by hand was tried and
  removed: it did little, and a press that slid through the grace zone on its way down often lost it.
- Silent mode (`silent: true`): no pill, no sound and no announcements at all, while the budget, the fade and the quiet
  fade run as usual, for when the dimming is wanted without the cue. With no pill there is no pause button; a pause made
  before going silent lasts until the Mac is plugged in.
- One sound when the person's own key press takes the level above the grace zone, not when macOS moves the level and
  not on entering the zone.
- Every change of the pill is animated: it and its button fade in (0.2 s) and out (0.4 s) together; the colored part
  glides to a new width and crossfades to a new color (0.4 s); the text and the button's symbol crossfade
  (0.15 s). Under Reduce Motion the colored part jumps to its width and
  every fade takes half as long. Stepping changes every half second read as jitter.
- VoiceOver hears when the cap is crossed, when the color band changes and when the brightness is back at the cap,
  since color alone carries the cue. Only the button takes clicks; the pill lets them through to the window beneath.

## Dimming

- Above the cap a budget of extra screen energy is spent, sized so full brightness lasts `strictnessMinutes` (2) on a
  good day; it is spent faster by √s, so the fade comes sooner when battery is short. A time before acting gives the
  person the chance to dim first, which is what trains.
- At or below the cap the budget refills in `refillFactor` × the strictness (6 minutes). A refill that took an hour made
  any raise in that hour fade within seconds.
- Once spent, the screen fades smoothly to the cap: light falls by a constant ratio each second, from full to the cap
  in `fadeSeconds` (60), so a fade from a lower level is shorter at the same perceived speed. It goes all the way to
  the cap. Stepping one key at a time, and steps proportional to the excess, were dropped: a constant-rate fade already
  lasts longer the higher it starts.
- For `holdSeconds` after the budget was last found spent it still counts as spent, so a small raise just after the
  fade reached the cap gets a hold and a fade like any other.
- A raise during the fade is respected for `holdSeconds` × (1 − 0.8 · cue), 30 s at the smallest cue and 6 s at the
  largest; each further raise in the same fade gets half the hold before it (a press ramping over two readings counts
  once, and a new hold never shortens a running one), so pressing repeatedly is not a free pin.
- The grace zone: from the cap up to the first key level above it (`graceSteps`, 1), whatever the battery and the cap.
  It is counted in key levels, not by the cue: scarcity grows as the battery drains (about 2 at half charge, with
  nothing unusual drawing), so a zone scaled by it held a whole key step only above about three-quarters charge and was
  empty most of a day on battery. A share of the screen power above the cap was tried next, and held one key step at a
  cap of 0.5 but not at 0.6. A fixed step of 1/16 was tried after that, and was wrong on the reference Mac: an app that
  takes over the brightness keys (there, one with its own combined hardware-and-software brightness scale) stepped them
  8.25 points apart, evenly from full to the bottom (MEASURED by a press-by-press sweep), so the first key level above a
  0.6 cap was 0.67, 7 points over. So the key levels are learned: where each of the person's own presses settles is
  noted, a level is trusted once seen three times (a key press lands on the same level every time; a dragged slider
  almost never does), and a level not seen for 60 days is forgotten, so a change of step replaces the old levels by
  itself. Until a level above the cap is trusted, the zone is `keyStep` (1/16, the system's own step) per level. The
  cap need not sit on a key level. In the zone no pill stays and no sound plays; 3 s after the last change the screen
  fades back to the cap at the fade's rate, which takes about 13 s from one step over a 0.6 cap, slow enough to read as
  settling. The budget is still spent there. It is where most of the noise came from: auto-brightness or a restored
  level landing just over the cap popped the pill up unasked. A raise by hand back into the zone within `holdSeconds` of
  a quiet fade is taken as meant: the pill stays and the budget runs as anywhere above the cap. Once the pill is up it
  stays until the level falls a fifth of the zone below its edge (unless the person lowered it), so small changes nobody
  made (auto-brightness near the edge) do not make it flicker. A fade that started above the zone carries on through
  it, the pill fading away as it enters. A pause pins the level in the zone too.
- A sleep refills the budget for its whole length; on the charger nothing is spent.
- A change counts as the person's own when someone was at the Mac at that moment and a moment before: macOS restoring
  the level after its idle dim comes on the first input after a long idle, so it does not count (no sound, no hold).
  "At the Mac" is read from the HID idle time, which the brightness keys reset; the session's idle time does not see
  them (measured: three presses of the brightness keys alone left it climbing), so with it a press of those keys alone
  never counted as the person's.

## Measuring

- Battery: remaining and full energy (the worn capacity). The battery chip updates its figures once a minute, exactly;
  each reading is a snapshot held for that minute, so a momentary spike can sit in it for 60 s.
- The rest of the Mac: from the chip's energy counter (`AccumulatedSystemLoad`, millijoules), which is a true total.
  For each one-minute interval, the counter's change gives the Mac's average power, less the screen's modeled power
  averaged over the same minute from the half-second level history; the estimate is the median of the last five such
  minutes. A spike counts for as long as it lasted, one spiky minute cannot move the median, and a sustained load wins
  it in about three minutes. Intervals that are not a clean minute (a sleep, a power change, a counter reset, missing
  history) are skipped. Before the first clean minute it falls back to the snapshot less the screen.
  Rejected: smoothing the snapshot and updating it only while brightness was steady (a spike was held and then frozen
  for as long as brightness moved, reading four times the real draw); and following macOS's own time remaining
  (measured to swing 2× within minutes, and its two figures disagree with each other).
- The Mac's usual draw, for the reference: the median of the last week's estimates, one every five minutes on battery,
  so it follows macOS updates and the way the Mac is used.
- Each clean minute is logged with this helper's time left beside macOS's, so a disagreement can be checked later.
- The screen's power curve, `power = wattsAtFull × level^gamma`, at its worst case for content. `pupillary calibrate`
  (on the charger, about 18 minutes) measures it on a full-white screen and checks black at two levels, which shows
  whether content matters on this panel. On a backlit LCD it should not; on OLED and local-dimming panels white is the
  costly case, so the white curve is the honest upper bound. Some OLEDs limit power on large white areas: on such a
  panel the calibration should also try part-white patterns and keep the highest (not built). `screenContentFactor`
  scales a curve measured with other content.

## Files

The helper writes its own state (`~/.config/brightness-by-power.json`) and the learned idle draw
(`brightness-by-power-idle.json`) and the levels the keys land on (`brightness-by-power-keylevels.json`); it never writes the settings (`brightness-by-power-settings.json`), so a person's
edit is never undone, and it reads them every minute. `calibrate` writes `brightness-by-power-calibration.json`, which
wins over the settings for the screen curve. A value that is not a positive number falls back to its default.

## Everything is derived

Times and rates come from the cap, the screen curve and six settings (`cap`, `strictnessMinutes`, `refillFactor`,
`fadeSeconds`, `holdSeconds`, `graceSteps`); none is written into the rule. Changing the cap moves the budget, the fade's
rate, the reference and the grace zone with it, so full brightness still lasts the strictness, the fade from full still
takes `fadeSeconds`, a spent budget still refills in `refillFactor` × the strictness, and the zone still ends at the
first key level above the cap (a test checks all of these at several caps). The defaults are a cap of 0.6, a strictness
of 2 minutes and a 60 s fade, chosen for a slightly firmer nudge than the first 3 minutes and 120 s. The one figure that does not follow the cap is
the rest of the Mac's draw before it is learned, which was measured with the screen at 0.5. Values measured on one Mac are defaults with their source named, overridable in the settings file.

## Not yet measured

Whether the screen takes fine brightness levels smoothly or in coarse steps (decides whether the fade looks smooth; each
half-second step of the 60 s fade changes light by about 0.9%, under the 1 to 2% the eye usually notices); whether
auto-brightness and the quiet fade pull against each other;
how the frosted pill reads over dark and busy backgrounds; whether content changes the reference Mac's screen power.

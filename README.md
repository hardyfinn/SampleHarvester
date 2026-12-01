# Sample Harvester

A Mac app (Apple Silicon) that listens through your recordings and pulls out **short sounds that end in silence**: drum hits, clicks, a note or two. It sorts them into rough groups, stacks near-identical hits so you only see the best one, and exports them with the group name first.

## Install

1. Download `Sample-Harvester-mac-arm64.zip` from the repo's **Releases** page ("preview" for branch builds, "latest" once merged to main).
2. Double-click the zip, then drag **Sample Harvester.app** into Applications.
3. The app isn't signed by Apple, so the first time you open it:
   - **macOS 14 or older:** right-click the app, choose **Open**, then **Open** again.
   - **macOS 15 or newer:** double-click it, close the warning, then go to **System Settings → Privacy & Security**, scroll down and press **Open Anyway**.
   - Or, in Terminal: `xattr -cr "/Applications/Sample Harvester.app"`

## Use

1. **Drop folders or files** on the window, or click the dashed box. Subfolders are included. It reads WAV, AIFF, MP3, M4A, FLAC and CAF.
2. Adjust the settings if needed, then press **Harvest** (⌘H).
3. Click pads to hear them, star the keepers, then export.
4. **Clear all** (top of the left side, or ⇧⌘⌫) empties the session: sources, hits and stars. The **×** next to a file under *Files with hits* removes just that file's hits. Neither touches your files on disk, and nothing is saved between sessions.

### Settings

| Setting | What it does | Start with |
|---|---|---|
| Longest hit | Sounds longer than this are ignored (up to 3 s) | 3.0 s |
| Silence level | Anything quieter than this counts as silence. Raise it (towards −40) for noisy recordings, lower it (towards −60 or −70) for very clean ones | −45 dB |
| Clean tail | How much silence must follow a sound before it counts as finished. Longer = fewer, cleaner hits | 80 ms |
| Skip first | Ignores the start of every file, e.g. a count-in or intro | off |
| Stack similar | Loose = big stacks (fewer pads); Tight = only very close matches stack. Changes instantly, no need to harvest again | Medium |

### The window

- **Timeline** (top): the selected file's waveform. Every hit is a coloured marker; click one to hear it. With several files, pick which one shows under **Files with hits** on the left.
- **Group tabs**: All, Kick, Snare/Clap, Hat/Metal, Perc, Tonal, Vocal, with hit counts.
- **Pads**: one per stack, showing the best hit. "+14 similar" opens the stack so you can hear the others, star them, or press **Use this** to make another take the pad's hit.
- **Right-click a pad** to move the whole stack to another group if the sorting got it wrong.
- **Drag a pad** straight into Ableton (or Finder).

### Keys

| Key | Action |
|---|---|
| Space | Play the selected pad |
| → / ↓ or N | Next pad, and play it |
| ← / ↑ or P | Previous pad, and play it |
| S | Star / unstar |
| Return | Open the selected stack |
| 0–6 | All / Kick / Snare-Clap / Hat-Metal / Perc / Tonal / Vocal |
| ⌘O | Add folders or files |
| ⌘H | Harvest |
| ⇧⌘⌫ | Clear all |

### Export

- **Export ★ starred** writes every starred hit.
- **Export best of each** writes the best hit of every stack.

You choose a folder; files go into group folders inside it, as 24-bit WAVs at the source sample rate with tiny fades:

```
Kick/kick 01 Jam 2026-11-20.wav
Kick/kick 01-3 Jam 2026-11-20.wav      (take 3 from the same stack)
Snare-Clap/snare 02 Field recording.wav
```

## How it works (short version)

- **Finding:** it measures loudness every 6 ms. A hit is a stretch that rises above the silence level and falls back below it for at least the clean tail, no longer than the longest-hit setting.
- **Sorting:** rough rules on brightness, noisiness, low/high energy, pitch clarity and pitch wobble. Kick, Hat and Snare/Clap are the most reliable; Perc catches what doesn't fit; Vocal is the roughest guess.
- **Stacking:** each hit gets a fingerprint (spectrum shape in 16 bands, decay shape, length, pitch). Hits whose fingerprints are close share a stack; the loudest unclipped one leads.

## For developers

- `Sources/HarvestCore`: finding, sorting, stacking, audio files. `Sources/SampleHarvester`: SwiftUI app. `Sources/HarvestCLI`: test runner.
- `proto/harvest.py` is the Python reference the Swift code was ported from; `proto/make_synth_jam.py` makes the test file.
- GitHub Actions (`.github/workflows/build.yml`) builds on macOS, runs the finder test on `Tests/audio/synth-jam.mp3`, bundles and ad-hoc signs the app, and publishes the zip.

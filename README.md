# Align lav delay (REAPER script)

A REAPER script that time-aligns the items on one microphone track to a reference microphone track, item by item, when the delay between the two mics changes over time.

## Why I wrote it

I received an AAF of an interview recorded on Bluetooth microphones. The delay between the microphones was floating, and after the AAF export I had hundreds of items that all needed to be aligned. When two mics that hear the same voice are out of time, even a few milliseconds cause comb filtering and a hollow, phasey sound.

Dialogue editors usually fix this with a phase-alignment plugin. Here, every one of the hundreds of items needed its own correction, so a script that measures and shifts each item separately was more useful to me. It does in one run what would otherwise mean zooming in on every clip by hand.

## How it works

- For every item on the lower track, the script finds the overlapping item on the upper (reference) track.
- It measures the pure time delay between them with normalised cross-correlation: a coarse search at 8 kHz over ±50 ms, then a fine search at 48 kHz for sample-accurate alignment. No polarity inversion is applied.
- Before measuring, both signals go through a 100–3000 Hz band-pass filter, so low rumble and high-frequency noise don't confuse the result.
- **Pass 1:** each pair is measured on its own.
- **Pass 2:** pairs with a weak correlation are measured again in a narrow ±3 ms window around the delay of the nearest good clip, because receiver drift is slow.
- If a clip still can't be confirmed, it gets the nearest good clip's delay and turns **orange**, or, if there is no good clip within 60 s, it is skipped and turns **red**, so you know exactly which clips to check by ear.
- Every shift is printed to the ReaScript console with its correlation value, and the whole run is one undo step.

## Installation

1. Download `Align_lav_delay.lua`.
2. In REAPER, open **Actions > Show action list > New action > Load ReaScript…** and choose the file.

## Usage

1. Put the reference microphone on one track and the microphone to align on the track below it.
2. Select exactly these **two tracks**: the upper one is the reference, the lower one is aligned.
3. Run the script from the action list.
4. Check the console summary and listen to any orange or red items.

By default the script shifts the take's start offset, so item edges stay where they are. Set `MODE = "position"` to move whole items instead.

## Settings

The settings are at the top of the script:

| Setting | Default | What it does |
|---|---|---|
| `MAX_LAG_MS` | 50 | Search range in pass 1, ± ms |
| `MODE` | `"contents"` | `"contents"` shifts the take offset, `"position"` moves the item |
| `MIN_OVERLAP` | 0.4 | Shortest overlap (s) that is measured |
| `MIN_CORR` | 0.08 | Correlation needed to accept a pass-1 result |
| `NARROW_MS` | 3.0 | Half-width of the pass-2 search around a neighbour's delay |
| `MIN_CORR_NARROW` | 0.03 | Correlation needed to accept a pass-2 result |
| `NEIGHBOUR_S` | 60 | Furthest distance (s) to borrow a neighbour's delay from |
| `FALLBACK` | `"neighbour"` | `"neighbour"` applies the neighbour's delay (orange), `"none"` skips (red) |
| `PREPROC` | `"band"` | `"band"` = 100–3000 Hz band-pass, `"preemph"` = pre-emphasis |

## About

Created by Fedor Balashov ([balashovsound.com](https://balashovsound.com)), an audio engineer in Berlin. Built with AI coding agents.

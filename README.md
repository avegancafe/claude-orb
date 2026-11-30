# Claude Orb

A borderless macOS app: a rotating ball of glossy black ferrofluid. Each ongoing Claude Code session pulls a tower up out of it, as if a magnet were above, and every change sends waves across the surface.

Early days, but the first version works end to end. A glossy black ferrofluid ball rotates in a floating, transparent window, run from a menu bar item. Claude Code sessions reach it through the `orb-hook` plugin. Each ongoing session claims an anchor where its magnet pulls up a tower, growing with the work done and yanked by every question. When the session goes done the tower snaps back and leaves a valley that erodes over time. Apart from a small raindrop every few seconds, nothing moves the fluid on its own: the waves come from these events, then settle. A waiting session's tower stretches up tall and rattles; click any tower to make it wiggle. History persists and can be exported and imported. Terrain, history format and look values are provisional until their design tickets close. The plan is a wayfinder map tracked in beads: run `bd list -l wayfinder:map`, and see [docs/wayfinding.md](docs/wayfinding.md).

## Install

On an Apple silicon Mac with macOS 14 or later:

```fish
brew trust avegancafe/tap   # Homebrew 7 loads third-party taps only once trusted
brew install --cask avegancafe/tap/claude-orb
open -a ClaudeOrb
```

Then connect Claude Code (below). Every push to `main` publishes a new release, so `brew upgrade --cask claude-orb` picks up the latest build. Releases are ad-hoc signed, not notarized; the cask clears the quarantine flag so Gatekeeper lets it open.

## Build and run

Needs macOS 14 or later and the Xcode Command Line Tools (`xcode-select --install`). Xcode itself isn't needed.

```fish
swift build
scripts/test.sh
swift run ClaudeOrb
```

To run it as a standalone menu bar app instead of from the terminal:

```fish
scripts/bundle.sh
open .build/ClaudeOrb.app
```

The two ways of running it keep separate settings (position, size, level): `swift run` stores them under the `ClaudeOrb` defaults domain, the bundled app under `dev.avegancafe.ClaudeOrb`. `defaults delete ClaudeOrb` resets the first.

The orb appears at the bottom-right of the screen with the menu bar. Drag the ball to turn it, and let go mid-swipe to fling it spinning; the fluid sloshes and the towers lag behind as it turns. Cmd-drag moves the orb around the screen. Click its bare surface to drop a rock in it: a crater, a splash back up and rings spreading out, bigger the harder you press on a Force Touch trackpad. Click a tower and it wiggles, a springy sideways jiggle that rings down. A waiting session's tower stands about 1.6 times as tall while it waits. Clicks around the ball go through to whatever is behind. The menu bar item shows or hides the orb, switches between floating above windows and sitting on the desktop, sets the size (240, 360, 480 or 960pt), and quits.

## Connect Claude Code

The `orb-hook` plugin sends Claude Code's session events to the orb. This repo is its own marketplace, called `orb`. While the repo is private, add it from a local checkout, then install the plugin:

```fish
claude plugin marketplace add ~/workspace/claude-orb
claude plugin install orb-hook@orb
```

Once the repo is public, `claude plugin marketplace add avegancafe/claude-orb` works too.

On every hook event it appends one JSON line to `~/Library/Application Support/ClaudeOrb/events.jsonl` (private to your user) and nothing else: it never contacts the app, never blocks a session, and prints nothing. The app reads that file when it starts and follows it while it runs, so it doesn't matter which one starts first. For now the app only logs events by session; run it with `swift run ClaudeOrb` to see them, or `log stream --predicate 'subsystem == "dev.avegancafe.ClaudeOrb"'`.

Each line keeps only what the orb needs: the session, the event name, the working folder, which subagent it came from (if any), the tool name and how long it took, why a session started or ended, and the notification type. Question text (AskUserQuestion), prompts, tool input, tool output and anything else in the payload never reach the file. Once the file reaches 5 MB it's renamed to `events.1.jsonl`, replacing the previous one, so it never takes more than about 10 MB.

## History

The orb remembers its sessions, their anchors, questions and work, in `~/Library/Application Support/ClaudeOrb/history.json`, so their marks outlive the event file. It saves a couple of seconds after anything changes and when it quits. To move it to another Mac, use **Export History…** in the menu bar item, then **Import History…** on the other Mac. Importing merges by session: sessions from both are kept, and where both have the same session, the one that saw activity more recently wins. If the history file is ever unreadable, the orb moves it aside as `history.corrupt-<time>.json` and starts fresh.

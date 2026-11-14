# Claude Orb

A borderless macOS app: a rotating, semi-matte orange spiky ball whose surface grows peaks and valleys as Claude Code sessions ask questions and do work.

Early days. The first slice runs: a spiky orange orb that rotates and warbles in a floating, transparent window, with a menu bar item. It doesn't show any sessions yet. The plan is a wayfinder map tracked in beads: run `bd list -l wayfinder:map`, and see [docs/wayfinding.md](docs/wayfinding.md).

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

The orb appears at the bottom-right of the screen with the menu bar. Drag the ball to move it; clicks around the ball go through to whatever is behind. The menu bar item shows or hides the orb, switches between floating above windows and sitting on the desktop, sets the size (240, 360 or 480pt), and quits.

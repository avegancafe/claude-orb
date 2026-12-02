# Claude Orb

A macOS app (still in planning) with a borderless, transparent window. Inside it a ball of semi-matte orange fluid rotates. Its surface shows Claude Code agent sessions: each ongoing session claims an **anchor**, where its **magnet** pulls up a **tower** that grows with the work done and bounces at every question. When the session goes done, the tower **snaps back** and leaves a **valley**, which slowly **erodes**. Every change sends **warble** (waves) across the fluid; nothing moves it on its own.

## Where things stand

The repo is in the **wayfinding** phase: decisions get settled before anything is built. Building runs alongside it: the epics "Orb walking skeleton" and "Orb v1: sessions on the surface" are done, so sessions show as anchors, towers, valleys and erosion. Choices the open design tickets will settle are marked `// PROVISIONAL: "<ticket title>"` in code. The plan lives in beads:

- **The map** is the epic labelled `wayfinder:map` (`bd list -l wayfinder:map`). Its body holds the destination, standing notes, decisions so far, the fog (Not yet specified) and what's out of scope. Read it first in any session.
- **Decision tickets** are the map's children, each labelled `wayfinder:<research|prototype|grilling|task>`. `bd ready` lists the frontier.
- Before working or editing the map, read [docs/wayfinding.md](docs/wayfinding.md), which covers how wayfinder operations map onto `bd` commands.

## Docs

- [GLOSSARY.md](GLOSSARY.md): the domain terms (session, anchor, magnet, tower, snap-back, valley, warble, wiggle, erosion). Use these terms exactly in tickets, code and docs. When you settle a new term, add it there.
- `docs/adr/`: architecture decisions that are hard to reverse. Create it when the first ADR is needed.

## Conventions

- Git: always rebase, never merge, both when updating branches and when landing PRs.
- Releases build, sign and ship from CI on merge to `main`, never by hand.
- Shell snippets for Kyle are written in fish syntax.
- Secrets are set with a CLI command, never pasted into files or set through a web dashboard.
- The orb is an original design, inspired by the Claude logo's warmth and starburst. It must never reproduce the logo itself.
- Only one body colour per theme (the default, Ferrofluid, is semi-matte orange), with no exception. Light (a rim light, fog) may tint the shading but is never a second body colour.

## Build & Test

A SwiftPM package that builds with the Command Line Tools alone; no Xcode project.

```fish
swift build                      # build everything
scripts/test.sh                  # run the tests (use this, not bare `swift test`)
swift run ClaudeOrb              # run the app from the terminal
scripts/bundle.sh; and open .build/ClaudeOrb.app   # or as a detached menu bar app
```

- **CI and releases** (`.github/workflows/`, on `macos-26`). `ci.yml` builds, tests and bundles every PR and main push. `release.yml` runs on every push to main:
  - It sets `ORB_VERSION=0.1.<run_number>` and `ORB_BUILD` (`scripts/bundle.sh` reads both into the plist; defaults 0.1.0 / 1).
  - It zips the ad-hoc-signed app with `ditto` (plain `zip` can break the signature) and publishes `v<version>` with `ClaudeOrb-<version>.zip`.
  - It bumps `Casks/claude-orb.rb` in the public tap `avegancafe/homebrew-tap` (`~/workspace/homebrew-tap`), pushing over the `TAP_DEPLOY_KEY` secret: a write deploy key on the tap. Rotate it with `ssh-keygen`, `gh repo deploy-key add --allow-write -R avegancafe/homebrew-tap` and `gh secret set TAP_DEPLOY_KEY`.
  - There is no Developer ID, so the cask's postflight strips `com.apple.quarantine`.
  - The repo is public so the cask can download release assets without a token.
- **Tests use swift-testing, run through `scripts/test.sh`.** With only the Command Line Tools installed, `Testing.framework` sits outside SwiftPM's search paths, and a bare `swift test` fails with "no such module 'Testing'". The script adds the path. It also passes `-disable-cross-import-overlays`, because the CLT ship swift-testing's `_Testing_Foundation` overlay without its module; without that flag, `import Foundation` next to `import Testing` fails to compile.
- **Shaders are compiled at runtime.** The CLT have no `metal` compiler, so the MSL lives in a Swift raw string (`Sources/OrbKit/OrbShaderSource.swift`) and is built with `makeLibrary(source:options:)`.
- **Raindrops and click ripples** (`Sources/OrbKit/OrbRain.swift`) are impulses into the fluid, never round a mark (`markClearance`). Raindrops come from a fixed schedule (`Raindrops`: 3-8 s apart, anywhere on the orb), so a restart never replays old ones. A click (`ClickRipple`, driven by `OrbView`'s mouse and `pressureChange` events) drops its rock on release, never while held, is called off by a drag or a tower, and is sized by Force Touch pressure (stage 2 boosted; mice get a fixed share). A click is a rock dropped in a lake (`OrbFluid.poke`, `rockPulses`): a crater punched in, a jet thrown up out of it `clickJetDelay` later, then the rest of a three-pulse ring train (`clickPulses`, 1 / 0.7 / 0.5) `clickPulseGap` apart (1 s; 2 s in Sea Urchin's slow, muffled fluid). All on whole animation steps, so on Cel they land on poses. Pressure sets the rock's size (`rockSize`: a pebble to a force click's big rock, `clickRockSizes`) as well as its weight; even a pebble carries 4× a raindrop's energy. Jelly's whole body squashes and wobbles back on impact (`clickBodyWobble`, `OrbFluid.bodySquash`, applied to the model matrix). A push never leaves the surface faster than `pushMaxSpeed`, and one landing within a mark's clearance does nothing. Each theme tunes `raindropInterval`, `raindropStrength`, `clickStrength`, `clickPulseGap` and `clickBodyWobble`. Hovering does nothing.
- **The fluid is simulated** (`Sources/OrbKit/OrbFluid.swift`, CPU): a damped wave equation (`h_tt = c²∇²h − γ·h_t − k·h + forcing`) on a 10k-point icosphere, stepped at a fixed 60 Hz, plus one spring per tower chasing its magnet's pull (`Mark.target(at:)`: base pull from work, flutter, work bumps; questions yank it). A magnet lasts from the session's first event until it ends (`Mark.hasMagnet`): SessionEnd, its `claude` process gone (`ProcessTree.isRunning`, checked by `SessionStore.tick` every 10 s and once after the launch replay, before any marks are drawn), or `SessionStore.silenceLimit` (6 h) of silence. Between turns (done, not ended) the tower stands quietly. A moving tower pushes the fluid round its foot, which is what makes waves. It keeps state between frames: the same time is a no-op, going back or a gap over `waveMaxCatchUp` restarts at rest, and towers there at the start stand still while ones that appear later rise. The theme sets c, γ, k and the spring (`OrbTheme.Motion`); on Cel it is advanced on twos.
- **The fluid can be a droplet instead** (`Sources/OrbKit/OrbDroplet.swift`; `FluidModel`, the menu bar's Fluid submenu, kept in UserDefaults as `orb.fluid`, default Droplet; `OrbFluid.model`; `OrbSnapshot --fluid droplet`, whose default stays waves so older stills compare like for like). The droplet is a linearised free drop: real spherical harmonics l = 2…`dropletMaxDegree`, each a damped oscillator at Rayleigh's ω_l² = Ω²·l(l−1)(l+2) with Lamb's γ_l = Γ·(l−1)(2l+1), stepped by its exact propagator (the top modes are stiff and overdamped). No l = 0, so the volume holds; l = 1 is the whole body's offset on a weak spring (`OrbFluid.bodyOffset`, applied to the model matrix beside Jelly's squash, which a droplet skips: its l = 2 is the squash; tower hit-testing and rock aiming ignore the offset). Everything that pushes the wave grid (tower feet, raindrops, clicks, the slosh, which is pure l = 1) pushes the droplet the same way: the per-point push is projected onto the modes (area-weighted, tapered towards L). A push spread over a whole small drop barely moves it, so kicks (clicks, raindrops) get `dropletKickGain`, steady pushes (tower feet, the slosh) the gentler `dropletForceGain`, and a push narrower than a click is counted by its strength rather than its area (`dropletNarrowPushBoost`), so a raindrop mostly jostles the whole body. The surface may reach `dropletMaxHeight` (a squash only shows at the silhouette), the body `dropletMaxOffset`; speeds are capped (`dropletMaxSpeed`, `dropletMaxBodySpeed`). Heights are `Y·a` with Accelerate, only when read. Ω and Γ come from each theme's wave speed and damping (the grid's l = 2 from c alone, so Sea urchin's stiff k doesn't make it the quickest drop; scaled by `dropletFrequencyScale`, `dropletDampingScale`). The wave grid's code is untouched in Waves mode. The droplet's look values sit at the bottom of `OrbDroplet.swift`; `dropletIdleJitter` (0) adds a tremble (`OrbSnapshot --jitter 0.4`). For motion, `OrbSnapshot --after <s>` sets how long after the rock or raindrop the click and rain scenarios render, and `--clip <n>` writes n more frames 1/24 s apart beside the still.
- **Anticipation** (`Sources/OrbKit/OrbAnticipation.swift`, `OrbBristle.swift`): while any session is waiting, the fluid bristles; the body never shakes. `Anticipation` is the level: it pops up within 0.3 s (`anticipationEaseIn`) and sinks back slower (`OrbRenderer.anticipation`, advanced each frame on the marks' clock, so on twos in Cel), and grows a little with more waiting sessions and a longer wait, capped at `anticipationMaxLevel`. `Bristle` turns it into spikes: sites start on a jittered cube-sphere cellular grid (one per `Style.cell`, in the rest frame), each with its own size, rank (sites join as the level grows: `bristleCoverage` of them at level 1, all at the cap) and twitch (two stepped noises at rates of its own, a pure function of time). While bristling they swarm: `Bristle.advance(to:level:)` carries them round on a few drifting eddies (`bristleEddies`; each turns the surface round its centre at a speed set by the distance from it, so the flow is divergence-free and never bunches or thins them), faster with the level; it keeps state with the fluid's clock rules, so a held pose holds. A drifting noise field (`Bristle.field`, `bristleFieldScale`, `bristleFieldDrift`, floor `bristleFieldFloor`) shades their heights from stubs to full points. Each frame each spike stands on its nearest render-mesh point's height and normal (found through fine cube-sphere buckets). They cover the whole surface, towers, valleys and a waiting tower's tip included. The spikes are their own instanced mesh (`OrbMesh.spike`, a per-frame instance buffer, `OrbRenderer.spikeCount`), not mesh displacement: the 41k-point mesh is ~1° per edge, far too coarse for tiny sharp points. Each stands on its mesh point's displaced position and normal (waves included) with a flared profile whose base meets the fluid tangentially, shaded by the theme's own `shade` (Sea Urchin prints them solid ink, too fine for a halftone dot). Density: `bristleCell` 0.05 rad gives about 3,700–5,800 sites per theme, `bristleCoverage` 0.85 of them standing at level 1 and the height field's floor (`bristleFieldFloor` 0.4) keeping even its low end visible, so the whole orb buzzes. Each theme has a `Bristle.Style` (Cel snaps and inks them with a sideways-swelled hull, Jelly's are round domes that sway and drift lazily, Sea Urchin's fine needles swarm slowest). `OrbSnapshot --demo-marks --demo-anticipation` renders them in full swing; `--demo-calm` makes the waiting demo session work instead.
- **A waiting tower rattles** side to side (`Mark.rattle`): a tangent offset added to its tip direction (`Mark.shaderData`'s `rattle`), mostly along one line fixed per session, on quick irregular noise (`waitingRattle`, `waitingRattleRate`), easing in over `waitingRattleOnset` and zero for any other state; the base, the body Gaussian, stays planted. Its pull keeps only the gentle idle flutter, but stretched: each tower in `OrbFluid` carries a `stretch` that eases to `waitingStretch` (1.6) while its session waits (`waitingStretchEaseIn`) and back to 1 after (`waitingStretchEaseOut`), multiplying the pull its spring chases. Its soft cap grows with it (`OrbLook.towerHeightLimit(stretch:)`, `waitingOvershootLimit`), so a wait ending never jumps the drawn height, and `OrbGeometry.maxRadius` is sized for the fully stretched tower plus a wave and the tallest spike, so it always fits the window. A fluid starting at rest stands a waiting tower tall at once.
- **Rendering per frame:** the `orb_radius` kernel displaces the 41k-point render mesh (towers and valleys analytically, waves from the fluid interpolated onto it), `orb_normals` takes each point's normal from the triangles round it, and every draw reads that buffer. Cel's ink is inverted hulls; on Apple GPUs (`OrbRenderer.readsFramebuffer`) they read the solids' depth from a tile-memory colour attachment, so the outer outline stays on the silhouette and interior lines only ink edges standing in front by `interiorLineThreshold`. Other GPUs fall back to one hull that also inks folds.
- **Gestures** (`OrbGesture`, wired in `OrbView`): a plain drag on the ball turns the orb, cmd-drag moves the window (kept fully on screen and saved, as before), and a press that doesn't move past 3 pt is a click: a rock on the bare ball, a wiggle on a tower. Which drag it is gets decided as the pointer crosses the threshold.
- **Clicking a tower wiggles it** (`Sources/OrbKit/OrbTowerHit.swift`). `OrbTowers.hit` tests the press, once at mouse-down, against each tower's axis as drawn: from its foot on its valley to its tip at the height and direction the renderer last drew (`OrbRenderer.towerHeights`, `towerTips`: lean, lag, rattle and wiggle included), at its drawn width or at least `towerHitRadius` points, skipping parts hidden behind the ball; the nearest to the viewer wins. Tips standing out past the ball's disc catch clicks too (`OrbView.updateClickThrough`); the space round them still passes through. On release the tower's tip gets a springy sideways swing (`TowerWiggles`: `towerWiggle` on a spring of `towerWiggleFrequency` and `towerWiggleDamping`, sideways on screen at the anchor) added to its tip like the rattle, on the marks' clock, so on twos in Cel. A drag that starts on a tower still turns the orb.
- **Turning by hand** (`OrbSpin`): an arcball, built from the drag's start each event, so the grabbed surface point stays under the pointer. The automatic spin is held while dragging (`OrbClock.tick`'s `spinRate`). On release the last ~80 ms of the drag fling it on, slowed by friction (`flingFriction`), and the spin eases back in over `spinEaseBack`. The turn is a view-space rotation on top of the spin and tilt; everything that needs the orb's orientation (the shader, hit-testing, where a rock lands) goes through `OrbRenderer.modelMatrix(spinTime:rotationSpeed:rotation:)`. The turn's angular acceleration (never the steady automatic spin's), smoothed and capped (`spinMaxAcceleration`), goes to the fluid in object space (`OrbFluid.setTurn`). There it tilts the surface against the turn, a slosh (`Motion.slosh`), and drives a lag spring that leaves towers' tips trailing and springing back (`towerLag`, `towerLagFrequency`, `towerLagDamping`; `OrbFluid.towerLag`; capped at `towerLagMax`). Both run in the fluid's steps, so they're on twos in Cel. Jelly's towers lag more on a bouncier spring; Sea Urchin is heavy and slow.
- **Layout:** `Sources/OrbKit` holds everything testable (renderer, look constants, placement maths); `Sources/ClaudeOrb` is the thin AppKit shell (panel, menu bar item, gestures, click-through). The offscreen-render test drives the real renderer, so it also proves the shader compiles.
- **Look values are placeholders**, all in `Sources/OrbKit/OrbLook.swift`. "How does the orb look and move?" tunes them.
- **Themes** (`Sources/OrbKit/OrbTheme.swift`) bundle a body colour, a shading model, motion and physics, and whether the clock steps "on twos" (`OrbClock.stepRate`; `OrbCadence` mixes ones, twos and threes from what's moving). A stepped theme holds its pose's clocks within a step — `time` and `wallTime`, so the fluid, the towers, the raindrops and the boops all step — while the spin's clock (`spinTime`) runs on with the frame, so the orb turns smoothly and the stepped motion reads as animation rather than as a slow orb. Ferrofluid (the default), Cel, J2 Navy, Jelly and Sea Urchin exist; the menu bar's Theme submenu picks one, kept in UserDefaults (`orb.theme`). A new theme is a new `static let` in `OrbTheme.all`, built from values in `OrbLook`; a new shading model also needs a `Shading` case and a branch in the shader's `shade`. Smooth shading takes an optional fresnel rim light (`Smooth.rimStrength`, 0 for none), which J2 Navy uses so its dark body keeps a silhouette on dark wallpapers. Jelly and Sea Urchin (a risograph halftone on toothy paper over drifting caustics) are stylized models with their own uniform block (`style`…`styleF`) and time: their shimmer runs on the wall clock, so it moves even with the shape held. Sea Urchin's halftone dots and paper tooth are printed on the orb in its rest frame, on a cube-sphere grid of cells (`sphereCell` in the shader), so they turn with it and stretch up towers; the light that sets their tone, and its caustics, stay put.
- **Jelly is see-through red jello** (`shadeJelly`; `OrbTheme.isTranslucent`), the only theme with alpha below 1 inside the silhouette. Each pixel's ray is traced through the body in the fragment shader, in the rest frame (fragment buffer 3 carries the body's inverse transform): bent at the surface, through the core (the unit sphere) plus the tower it starts in, and through any chunk. Light is absorbed along that path (Beer-Lambert; `jellyColor` is what one reference path lets through), so thin edges are clear and the middle deep red; on top go a fresnel reflection of the room, a wet highlight and a caustic glow opposite the light. The window can only dim what's behind it by one alpha, never filter it, so alpha is how much it dims (`jellySeeThrough`) and the red let through past that is added as light over `jellyBackdropLevel`; the output is premultiplied, with alpha raised under bright light. No ink: its edges stay clear. Hit-testing is the ball's disc and the towers, never alpha, so it still catches clicks. `OrbSnapshot --background checker` lays a frame over a checkerboard to show what it lets through.
- **Jelly's chunks** (`Sources/OrbKit/OrbChunks.swift`, `JellyChunks`): a few rough cubes of denser, cloudier gelatin, each with a place in the rest frame (seeded), drifting and tumbling slowly on the wall clock. Each hangs on a spring (`jellyChunkFrequency`, `jellyChunkDamping`) in view space chasing where the body's final transform carries it, so the spin, a drag and the click squash all leave them lagging, swaying, then settling, without the chunks knowing about any of them; a click (`OrbFluid.recentImpacts`) also shoves them away from the rock, and waves over them bob them. They're kept within `jellyChunkReach` of the middle (corners included), well inside `jellyInnerSurface`, so they never poke out. Same clock rules as the fluid. The shader ray-traces them as boxes on the pixel's path (no separate draw, so no blending, culling or draw-order changes); they're drawn nowhere else. Ink hulls draw for any theme with `hasInk`. Per-theme physics is `OrbTheme.Motion` (Jelly: a springy, lightly damped magnet and sloshing waves; Sea Urchin: heavy drag, muffled ripples and a slow current swaying each spine via `currentSway`), and `towerWidthScale` narrows Sea Urchin's towers into spines. Sea Urchin's bubbles (`OrbBubbles.swift`) are a pure function of time and the working marks, drawn in its fragment shader on the body only, so they pop at the silhouette. `ThemeTests` checks every theme's body hue. `OrbSnapshot --theme cel` renders one; `--spin 25` turns it 25° further with the time held.
- **Events reach the app through the event file.** The `orb-hook` plugin (`plugin/`, listed by the in-repo marketplace `orb` in `.claude-plugin/marketplace.json`) runs `plugin/bin/orb-hook` on every hook event. It appends one JSON line to `~/Library/Application Support/ClaudeOrb/events.jsonl`, always exits 0 and prints nothing.
  - **Allowlist, not denylist:** the `%KEEP` table in `orb-hook` lists the fields kept per event. New payload fields stay out until someone adds them there. No user content is kept: an AskUserQuestion call is recorded by its tool name only, never its question text. Parsing uses JSON::XS, which ships with macOS (about 9 ms for a 2 MB payload; pure-perl JSON::PP takes about 650 ms and is only a fallback).
  - **Rotation:** at 5 MB (`CLAUDE_ORB_EVENT_FILE_MAX_BYTES` overrides it, for tests), the file is renamed to `events.1.jsonl`, replacing the old one, under a lock file (`events.jsonl.lock`).
  - The app's `EventTail` replays `events.1.jsonl` then `events.jsonl` on launch, then follows the file across renames and truncation. `CLAUDE_ORB_EVENT_FILE` overrides the path for both sides; keep the default in step between `orb-hook` and `EventFile.swift`. Plugin names can't start with `claude-` (reserved), hence `orb-hook`. `claude plugin validate .` checks the manifests.
- **Events become sessions in `SessionStore`** (`Sources/OrbKit/SessionStore.swift`): each session gets an anchor (`Anchor.swift`: seeded value noise, FNV-1a of the session id, at least 25° from other anchors), a live state, a question count and work seconds. The rules are marked `// PROVISIONAL: "How do sessions shape the terrain?"` until that decision lands. The app's `EventLogger` feeds it and logs live-state changes; `OrbMarks.swift` turns sessions into the marks the renderer draws.
- **The history file keeps sessions past the event file's rotation**: `~/Library/Application Support/ClaudeOrb/history.json` (`CLAUDE_ORB_HISTORY_FILE` overrides it). `OrbHistory.swift` defines the format and `HistoryFile.swift` the file handling; the format is marked `// PROVISIONAL: "What's in the history file?"`.
  - **At launch**, the app loads the history, seeds `SessionStore(history:)`, then replays the event file on top. Each history session carries `lastEventNanos`; replayed events at or before it are skipped, so a replay changes nothing.
  - **Saving** is atomic and private (0600), 2 s after a change and on quit.
  - **A file the app can't use:** an unreadable one is moved to `history.corrupt-<UTC timestamp>.json` and the app starts fresh. A file with a newer `version` is left alone and not saved over.
  - **Import** merges by session id: the union of both, and for a duplicate id the later `lastEventAt` wins.
- **Trying the hooks without installing them:** run a session with the plugin loaded for that session only, pointed at a scratch event file:

  ```fish
  env CLAUDE_ORB_EVENT_FILE=/tmp/orb-events.jsonl claude -p "read README.md" --plugin-dir plugin --allowedTools Read
  env CLAUDE_ORB_EVENT_FILE=/tmp/orb-events.jsonl swift run ClaudeOrb   # replays and logs them by session
  ```

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:1105d646 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Do not run git commits, git pushes, or Dolt remote sync unless explicitly asked. At handoff, report changed files, validation, and suggested next commands.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same conservative git policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Handle git/sync by active profile**:
   ```bash
   # Conservative/minimal/default: report status and proposed commands; wait for approval.
   git status

   # Team-maintainer opt-in only, unless current instructions forbid it:
   git pull --rebase
   git push
   git status
   ```
5. **Hand off** - Summarize changes, validation, issue status, and any blocked sync/commit/push step

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Do not commit or push without clear authority from the active profile or the current user request.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->

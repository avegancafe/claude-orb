# Claude Orb

A macOS app (still in planning) with a borderless, transparent window. Inside it a semi-matte orange spiky ball rotates and warbles. Its surface shows Claude Code agent sessions: each session claims an **anchor**, raises a **peak** for every question it asks you, and digs a **valley** as it works. Old marks slowly **erode**.

## Where things stand

The repo is in the **wayfinding** phase: decisions get settled before anything is built. There's no app code yet. The plan lives in beads:

- **The map** is the epic labelled `wayfinder:map` (`bd list -l wayfinder:map`). Its body holds the destination, standing notes, decisions so far, the fog (Not yet specified) and what's out of scope. Read it first in any session.
- **Decision tickets** are the map's children, each labelled `wayfinder:<research|prototype|grilling|task>`. `bd ready` lists the frontier.
- Before working or editing the map, read [docs/wayfinding.md](docs/wayfinding.md), which covers how wayfinder operations map onto `bd` commands.

## Docs

- [GLOSSARY.md](GLOSSARY.md): the domain terms (session, anchor, peak, valley, pin, erosion). Use these terms exactly in tickets, code and docs. When you settle a new term, add it there.
- `docs/adr/`: architecture decisions that are hard to reverse. Create it when the first ADR is needed.

## Conventions

- Git: always rebase, never merge, both when updating branches and when landing PRs.
- Releases build, sign and ship from CI on merge to `main`, never by hand.
- Shell snippets for Kyle are written in fish syntax.
- Secrets are set with a CLI command, never pasted into files or set through a web dashboard.
- The orb is an original design, inspired by the Claude logo's warmth and starburst. It must never reproduce the logo itself.
- Only one color: semi-matte orange. The single exception is the small Anthropic-red pin on an anchor waiting for the user.

## Build & Test

No code yet. Once the rendering stack is decided ("Which rendering stack draws the orb?"), add the build and test commands here.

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

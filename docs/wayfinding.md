# Wayfinding in this repo

This repo charts its route with the wayfinder workflow, and beads (`bd`) is its tracker. This doc covers the wayfinder operations as they work in beads.

## Objects

- **Map**: a `bd` epic labelled `wayfinder:map`. Find it with `bd list -l wayfinder:map`. It's an index, not a store: each closed ticket gets one gist line under *Decisions so far*, naming the ticket by its title, and the detail stays on the ticket.
- **Ticket**: a child bead of the map (`--parent <map-id>`), with type `task`, one `wayfinder:<research|prototype|grilling|task>` label, and a body that opens with `## Question`. Children inherit the parent's labels, so create them with `--no-inherit-labels`. Otherwise they come out tagged as maps too.
- **Blocking**: a native beads dependency: `bd dep <blocker> --blocks <blocked>`.
- **Frontier**: `bd ready`, minus the map epic itself, minus anything with an assignee.

## Operations

| Wayfinder step | bd |
|---|---|
| Load the map | `bd show <map-id>` |
| List the frontier | `bd ready` |
| Claim a ticket, before any work | `bd update <id> --claim` |
| Zoom into a ticket | `bd show <id>` |
| Record a resolution | `bd comments add <id> "<answer>"`, then `bd close <id>`, then add one gist line to the map body (`bd update <map-id> --body-file <file>`) |
| Add tickets | create them all first, then wire `bd dep` edges in a second pass, since ids have to exist before they can reference each other |
| Graduate fog | create the ticket and delete its patch from *Not yet specified* in the same edit |
| Rule something out of scope | `bd close <id>` and add one line under *Out of scope* saying why. It never goes in *Decisions so far* |

When writing for Kyle, refer to tickets by title. If an id is needed, put it inside the title's link; a bare id never stands in for the title.

## Sync

Beads data lives in a local Dolt database and syncs through `refs/dolt/data` on the GitHub remote, separate from the code branches. When you start, run `bd dolt pull`. Run `bd dolt push` after changing beads, in the same session.

## Sessions

Each session resolves one ticket, except research tickets, which can run in parallel as subagents. Expect other sessions to be editing the tracker at the same time.

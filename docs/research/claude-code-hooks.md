# What can Claude Code hooks tell the orb?

Research for the decision ticket "What can Claude Code hooks tell the orb?". Researched 2026-11-14 against Claude Code v2.1.325 (the newest entry in the [changelog](https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md)).

Primary sources:

- Hooks reference: <https://code.claude.com/docs/en/hooks> (cited below as **[ref]**)
- Hooks guide: <https://code.claude.com/docs/en/hooks-guide> (**[guide]**)
- Changelog: <https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md> (**[cl]**, with the version that introduced each item)
- Sessions: <https://code.claude.com/docs/en/how-claude-code-works#resume-or-fork-sessions> and <https://code.claude.com/docs/en/agent-sdk/sessions>
- Status line: <https://code.claude.com/docs/en/statusline>
- Plugin components: <https://code.claude.com/docs/en/plugins/components>
- Apple App Sandbox entitlements: <https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html>

## Answer in brief

Hooks can tell the orb everything it needs: when a session starts, when it asks the user something, when it works and how much, and when it stops. Every payload carries a `session_id` that stays the same across resume and compaction.

**Recommendation:** ship one small helper binary, `orb-hook`, and register it as a **synchronous `command` hook in exec form** on about a dozen events. It reads the hook JSON from stdin, adds a timestamp and its parent PID, appends one line to a spool file the app owns, and **always exits 0** with no stdout. The app tails the spool file. It never has to be running, and it replays anything it missed on launch. Install the hooks as a **Claude Code plugin** (`hooks/hooks.json`) rather than by editing `~/.claude/settings.json`. Ship the app outside the Mac App Store sandbox (Developer ID with notarization). The reasoning is in [Recommendation](#recommendation).

Native `http` hooks look tempting, but they can't serve `SessionStart`. They also put a "hook error" notice in the user's transcript whenever the app isn't running.

## 1. Events that map to the orb's live state

### Fields every event carries

Every event receives these fields. A command hook gets them on stdin; an HTTP hook gets them as the POST body [ref, "Common input fields"]:

| Field | Notes |
| :- | :- |
| `session_id` | Current session identifier |
| `prompt_id` | UUID of the prompt being processed |
| `transcript_path` | Path to the session JSONL. "It may lag the current turn" |
| `cwd` | Working directory when the hook fired |
| `scratchpad_dir` | v2.1.257+ |
| `permission_mode` | `"default"`, `"plan"`, `"acceptEdits"`, `"auto"`, `"dontAsk"`, `"bypassPermissions"` |
| `effort` | `{ "level": "low" \| "medium" \| "high" \| "xhigh" \| "max" }` |
| `hook_event_name` | Name of the event that fired |
| `agent_id`, `agent_type` | Present when the hook fires inside a subagent or teammate, or with `--agent` |

Only `SessionStart` may also carry `model` [ref].

### Session starts: claim an anchor

**`SessionStart`** fires "when a session begins or resumes" [ref]. Its matcher and input field `source` take these values:

| `source` | When | Effect on the orb |
| :- | :- | :- |
| `startup` | New session | Claim a new anchor |
| `resume` | `--resume`, `--continue`, `/resume` | Same `session_id`, so reuse the existing anchor |
| `clear` | `/clear` | New session (see the note on `/clear` under [Stable fields](#2-stable-fields-and-session_id-identity)) |
| `compact` | Auto or manual compaction | Same session; nothing to do |
| `fork` | `--fork-session`, `/fork`, `/branch` | New `session_id` |

Other `SessionStart` input fields: `model` (may be absent), `agent_type`, `session_title`. On `resume`/`fork` (v2.1.251+) it also sends `seconds_since_last_response`, `context_tokens`, `prompt_cache_likely_expired` and `estimated_cache_write_usd` [ref]. `fork` was split out from `resume` in v2.1.214 [cl].

Constraints:

- "Only `type: "command"` and `type: "mcp_tool"` hooks are supported" on `SessionStart` [ref]. **There are no HTTP hooks here.**
- Interactive `SessionStart` hooks "run in the background … Claude's first response still waits for the hooks to finish" [ref]. The hook must be fast.

### Asking the user something: raise a peak and show the pin

There are three signals, and they fire at different times.

1. **`AskUserQuestion` through `PreToolUse` / `PostToolUse`.** This is the clean way to detect "Claude asked a question".
   - `PreToolUse` with `tool_name: "AskUserQuestion"` fires before the dialog shows. `tool_input.questions` holds the questions [ref, PreToolUse tool-specific fields]. Raise a peak and go **waiting**.
   - `PostToolUse` with the same `tool_name`/`tool_use_id` fires once the user has answered. `tool_response` is included [ref]. Return to **working**.
   - Matchers match `tool_name`, so `"matcher": "AskUserQuestion"` works [ref, "Matcher rules"].
   - If the user presses Esc on the dialog, the turn is interrupted. `Stop` "does not run if the stoppage occurred due to a user interrupt" [ref], so no closing event arrives. See [Gaps](#gaps-and-edge-cases).
2. **`PermissionRequest`** fires "when Claude Code is about to ask you for permission to use a tool" [ref], immediately, with no delay. Input: `tool_name`, `tool_input`, `permission_suggestions` (there is no `tool_use_id`). This is the earliest signal that the session is waiting on a permission dialog. No event marks "permission answered". The next `PostToolUse`, `PostToolUseFailure`, `PermissionDenied` (auto mode only), `UserPromptSubmit` or `Stop` closes it implicitly. **Product decision:** should a permission prompt raise a peak (it is the session asking the user something), or only show the pin? The ticket's glossary says a peak is added "each time it asks the user something", which arguably includes permission prompts.
3. **`Notification`**, matched on `notification_type`, with input `message`, optional `title`, and `notification_type` [ref]. The relevant types:
   - `permission_prompt`: a permission prompt "has waited about six seconds". In terminal sessions "each keystroke defers it", and the reference says "to run a hook immediately when Claude asks for permission … use PermissionRequest instead" [ref]. It is too late and too fuzzy to drive the pin, but it can back up the other signals.
   - `idle_prompt`: "Claude finished responding about 60 seconds ago and you haven't typed since" [guide]. Since v2.1.288 it no longer fires while background agents are still running [cl]. It's useful as a late "this session is idle" confirmation.
   - `elicitation_dialog` / `elicitation_url_dialog`: an MCP server is asking the user for input, after about 6 s without typing. These are also questions and can raise a peak.
   - `agent_needs_input` / `agent_completed`: background sessions while agent view is open.
   - Others: `auth_success`, `elicitation_complete`, `elicitation_response`, `quota_auto_resume_*`, `plugin_notification`.
   - "Notification hooks can't block or modify notifications" [ref], so they're purely observational, which suits the orb.

Not verified: whether `AskUserQuestion` also fires `PermissionRequest`. The docs don't say. The changelog describes interactive tools like `AskUserQuestion` as normally going through "the permission prompt" (v2.1.69 fix) [cl], so it might. Dedupe on (`session_id`, `tool_name == "AskUserQuestion"`) so the same question never raises two peaks.

### Working: dig the valley

- **`UserPromptSubmit`**: a prompt was submitted. Input: `prompt`, plus `session_title` when set [ref]. It also fires on turns Claude Code starts on its own: scheduled tasks or `/loop`, a background subagent reporting back, and cross-session messages [ref]. This is the start of a working turn and clears **waiting**. Its default timeout is 30 s.
- **`PreToolUse`**: `tool_name`, `tool_input`, `tool_use_id`, plus `mcp_server` for MCP tools [ref].
- **`PostToolUse`**: `tool_name`, `tool_input`, `tool_response`, `tool_use_id`, `duration_ms` [ref]. `duration_ms` "excludes time spent in permission prompts and PreToolUse hooks" and was added in v2.1.119 [cl].
- **`PostToolUseFailure`**: `error`, `is_interrupt`, `duration_ms` [ref].
- **`PostToolBatch`**: one event per batch of parallel tool calls, carrying a `tool_calls[]` array [ref]. It can replace per-call `PostToolUse` if call volume ever matters.
- **`SubagentStart`** (`agent_id`, `agent_type`) and **`SubagentStop`** (`agent_id`, `agent_type`, `agent_transcript_path`, `last_assistant_message`, …) [ref]. Hooks from settings and plugins also run inside subagents and carry `agent_id` there [ref], so a subagent's tool calls dig the parent session's valley too.
- `PreCompact` / `PostCompact` (`trigger`: `manual` | `auto`) [ref] are housekeeping, not work.

### Stopping and ending: go still

- **`Stop`**: "when Claude finishes responding" [ref]. Input: `stop_hook_active`, `last_assistant_message`, `background_tasks[]`, `session_crons[]`. It fires at the end of every turn, not only when the task is complete [guide]. The orb should go **done** at this point. If `background_tasks` is non-empty, the session is "paused waiting for background work to wake it back up" [ref], so the orb could keep a faint ripple. Stop **does not fire on user interrupt** [ref].
- **`StopFailure`** fires instead of `Stop` when the turn ends on an API error. `error` is one of `rate_limit`, `overloaded`, `authentication_failed`, `oauth_org_not_allowed`, `account_on_hold`, `billing_error`, `invalid_request`, `model_not_found`, `server_error`, `max_output_tokens`, `cloud_credential_error` or `unknown`, with optional `error_details` [ref]. Treat it as **done**.
- **`SubagentStop`** means a subagent finished, not the session. Don't treat it as done.
- **`SessionEnd`**: the session terminated. Input `reason` is one of `clear`, `resume` (switched away with interactive `/resume`), `logout`, `prompt_input_exit` or `other`. `bypass_permissions_disabled` was removed in v2.1.234 [ref]. SessionEnd hooks share a **1.5 s budget** by default. "Timeouts set on plugin-provided hooks don't raise the budget" [ref]. An append to a file fits easily. Since v2.1.300 it fires even when you exit with a background command still running [cl].

## 2. Stable fields and `session_id` identity

- The common fields above are all documented in the reference. The ones the orb should rely on are `session_id`, `hook_event_name`, `cwd`, `transcript_path`, `permission_mode` and `agent_id`/`agent_type`. `prompt_id`, `scratchpad_dir` and `effort` are newer, so treat them as optional.
- **Resume keeps the ID.** "Resuming a session with `claude --continue` or `claude --resume` reopens it under the same session ID … Forking with `--fork-session` or `/branch` copies the history into a new session ID" ([how Claude Code works](https://code.claude.com/docs/en/how-claude-code-works#resume-or-fork-sessions)). So a resumed session should return to its old anchor.
- **Compaction keeps the ID.** `SessionStart` fires with `source: "compact"` inside the same session. Compaction isn't listed as a `SessionEnd` reason, and resume/compact are presented as continuing the same session [ref]. Not stated outright, but it follows from these.
- **`/clear` starts a new session.** `SessionEnd` fires with `reason: "clear"`, then `SessionStart` with `source: "clear"` [ref]. The status line docs say the cost "resets to $0 when `/clear` starts a new session" ([statusline](https://code.claude.com/docs/en/statusline)). That strongly implies a new `session_id`, but **no page states the ID changes on `/clear`**. Verify empirically before the product decision ("does `/clear` get a new anchor?") depends on it.
- The same ID is exported as `CLAUDE_CODE_SESSION_ID` to Bash tool subprocesses (v2.1.132) and stdio MCP servers [cl].
- Transcripts live at `~/.claude/projects/<encoded-cwd>/<session-id>.jsonl` ([SDK sessions](https://code.claude.com/docs/en/agent-sdk/sessions)).

## 3. Measures of "work" available

| Measure | Source | Notes |
| :- | :- | :- |
| Tool-call count | Count `PostToolUse` (+ `PostToolUseFailure`) per `session_id` | Most robust and fully documented |
| Tool kind | `tool_name` (e.g. `Bash`, `Edit`, `Write`, `mcp__server__tool`) | Could weight edits more than reads |
| Tool duration | `duration_ms` on `PostToolUse`/`PostToolUseFailure` | v2.1.119+, optional field |
| Turn count / turn wall time | `UserPromptSubmit` → `Stop` timestamps (the helper stamps them) | Hooks carry no timestamp, so add your own |
| Subagent activity | `SubagentStart`/`SubagentStop`, `agent_id` on nested tool events | |
| Context size | `context_tokens` on `SessionStart` (resume/fork only) | Sparse |
| Token usage, cost, lines changed | Status line JSON: `cost.total_cost_usd`, `cost.total_duration_ms`, `cost.total_lines_added/removed`, `context_window.*` ([statusline](https://code.claude.com/docs/en/statusline)) | The user has only one status line, so the orb shouldn't take it over |
| Token usage per message | `usage` blocks in the transcript JSONL at `transcript_path` | **The transcript format isn't a documented contract.** Read it only as a best-effort extra |

Recommendation: the valley's depth should be a function of tool-call count, optionally weighted by `duration_ms`. Both are documented and arrive with no extra reads.

## 4. How a hook reaches a long-running macOS app

| Option | Latency | App not running | Blocks session? | Sandbox | Concurrency | Verdict |
| :- | :- | :- | :- | :- | :- | :- |
| **Native `http` hook** to `localhost` | One local POST | Connection refused counts as a **non-blocking error** [ref], so the user sees a `<hook> hook error` notice in the transcript on every event | Waits up to `timeout` (default **600 s**) if the app accepts but hangs; must set a small `timeout` | Sandboxed app needs `com.apple.security.network.server` ([Apple](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html)) | Fine | **No.** It can't serve `SessionStart` (command/mcp_tool only [ref]), it buffers nothing, and it's noisy when the app is closed. Users can also block it via `allowedHttpHookUrls` [ref]. HTTP hooks date from v2.1.63 [cl] |
| **Command hook → Unix domain socket** | Sub-millisecond | Connect fails; the helper must fall back to a file anyway | Only if the helper waits | A sandboxed app must put the socket in its container or app group container | Fine | Workable, but you end up building the spool anyway |
| **Command hook → append to spool file; app watches it** | Process spawn plus append (a few ms); the app sees it via kqueue/`DispatchSource` on the file almost at once | **Works unchanged.** Lines wait on disk and the app replays them from its saved offset on launch | No: an append never waits on the app | Unsandboxed app: any path, e.g. `~/Library/Application Support/<app>/`. Sandboxed: app group container `~/Library/Group Containers/<group-id>/` (Apple) | Small `O_APPEND` writes from many sessions interleave safely as whole lines when each line goes out in one `write()` (keep lines small; fact from POSIX `O_APPEND` semantics, not from Claude Code docs) | **Yes** |

Notes:

- Command hooks get the JSON on stdin and run "with Claude Code's environment" [ref]. Exec form (`"args": [...]`) skips the shell, so there's no profile-echo or quoting breakage [guide, "Hook error in output"].
- Synchronous or `async: true`? With `async: true` Claude Code doesn't wait and **doesn't enforce `timeout`** [ref]. But "each execution creates a separate background process" [ref], so two near-simultaneous events (`PreToolUse`/`PostToolUse` of a fast tool) could land out of order. A synchronous append costs only milliseconds and keeps the order, so prefer **synchronous with a short `timeout`** (e.g. 5 s; 2 s on `SessionEnd`, which shares a 1.5 s default budget). Stamp each line with a high-resolution time anyway, so the app can sort.
- Also record the helper's parent process ID: with exec form the parent should be the `claude` process. The app can then check whether a session is still alive when no `SessionEnd` ever arrives (crash, `kill -9`, closed terminal). This is an inference; the docs don't describe the process tree.

## 5. When the app isn't running

Exit-code semantics [ref, "Exit code semantics"]:

- **0**: success. Stdout is parsed as JSON only if it's a single JSON object, so **print nothing**.
- **2**: a *blocking* error on events that support blocking (`PreToolUse`, `UserPromptSubmit`, `Stop`, `PreCompact`, …). **The orb must never exit 2.** It would block tools, block prompts, or force Claude to keep going on `Stop`.
- **Anything else**: non-blocking, but shows a `<hook name> hook error` notice in the transcript. Avoid it: catch every error and exit 0.
- Don't set `onFailure: "block"` (added v2.1.295 [cl]). Without it, failures, timeouts and spawn errors are non-blocking [ref].
- HTTP failures (non-2xx, connection refused) are non-blocking errors. Timeouts cancel the hook and discard its output [ref].

The rules for `orb-hook`:

1. Read stdin, then append one line: `{ "t": <ns>, "ppid": <pid>, "event": <raw hook JSON> }`.
2. Never contact the app and never wait on anything but the local append.
3. On any failure (disk full, missing directory), create the directory if possible; otherwise drop the event silently. Always exit 0 with empty stdout.
4. The spool file *is* the buffer. On launch the app reads from its last saved byte offset, rebuilds each session's live state, then keeps tailing. The app rotates or truncates the file once events are folded into the history file.

Workspace trust: in interactive sessions, Claude Code "holds back hooks from every settings file, including your own `~/.claude/settings.json`, until you accept the workspace trust dialog" [ref]. A session in a never-trusted folder sends nothing until the user trusts it. That's acceptable, but worth knowing when debugging. `disableAllHooks` or `--settings '{"disableAllHooks": true}'` also silences the orb [ref].

## 6. Where hooks live and how the app installs them

Locations [ref, guide "Configure hook location"]: `~/.claude/settings.json` (all projects), `.claude/settings.json` / `.claude/settings.local.json` (one project), managed policy, **plugin `hooks/hooks.json`** ("when the plugin is enabled"), and skill or subagent frontmatter. Entries from all levels **merge** rather than replace each other, and settings-file and plugin hooks also run inside subagents. Direct edits to settings files are "normally picked up automatically by the file watcher" [guide].

How the app could install them:

1. **Plugin (preferred).** A small plugin, which could live in this repo and double as its own marketplace, with `hooks/hooks.json` calling `${CLAUDE_PLUGIN_ROOT}/bin/orb-hook` in exec form. Plugin hooks register as soon as a session loads the plugin and fire on all their events [plugins/components]. Each hook process gets `CLAUDE_PLUGIN_ROOT` and `CLAUDE_PLUGIN_DATA`. `CLAUDE_PLUGIN_DATA` resolves to `~/.claude/plugins/data/<id>/` and survives updates [plugins/components]. The app's onboarding can run `claude plugin install <plugin>@<marketplace>` (or tell the user to run `/plugin install`). Uninstalling is clean, and the user's settings file is never touched. One caveat: plugin hook timeouts don't raise the `SessionEnd` budget [ref], which doesn't matter for an append.
2. **Merging into `~/.claude/settings.json`.** The app reads the file, adds its matcher groups under `hooks.<Event>` (tagged so they can be found and removed later) and writes it back atomically. It works without a marketplace, but it edits a file the user owns. It also needs care around comments, trailing commas, and concurrent writes by Claude Code itself.

Not verified: the plugin manifest reference page (<https://code.claude.com/docs/en/plugins-reference>) didn't load during this research, so the exact `claude plugin install` / marketplace flags come only from the plugin components page.

## Gaps and edge cases

- **Esc / interrupt:** `Stop` doesn't fire [ref], so a session can look **working** or **waiting** forever. Mitigations: the next `UserPromptSubmit` resets the state; `Notification idle_prompt` about 60 s later confirms idle (not verified that it fires after an interrupt); and the app can decay to done after N minutes with no events.
- **Crash or kill:** no `SessionEnd`. Use the PPID liveness check.
- **Missed `SessionStart`** (orb plugin enabled mid-session, or untrusted folder later trusted): create the anchor lazily on the first event seen for an unknown `session_id`.
- **The same session open in two terminals** shares one `session_id` (see [sessions](https://code.claude.com/docs/en/sessions.md), not examined in detail).
- **Remote and cloud sessions** don't run local hooks on this Mac, so the orb only sees local sessions, which matches the glossary's definition of a session.

## Recommendation

**Use a synchronous, exec-form `command` hook (`orb-hook`), shipped as a Claude Code plugin, that appends each event as one JSON line to a spool file the app tails. Have it always exit 0 and print nothing.** Register it on `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `SubagentStart`, `SubagentStop`, `Stop`, `StopFailure` and `SessionEnd`.

Mapping to the glossary:

- `SessionStart` claims an **anchor**. `resume`/`compact` keep the same anchor, because `session_id` is unchanged.
- `PreToolUse[AskUserQuestion]` raises a **peak** and sets **waiting**, which shows the **pin**. `PermissionRequest` and `Notification[elicitation_*]` set **waiting** too (whether they also raise a peak is a product call).
- `UserPromptSubmit` and `PreToolUse`/`PostToolUse` set **working**. Each tool call deepens the **valley**, weighted by `duration_ms` if wanted.
- `Stop`/`StopFailure`/`SessionEnd` set **done**.

Why:

1. **It covers every event.** HTTP hooks can't run on `SessionStart` [ref], so a pure-HTTP design can't claim anchors.
2. **It never hurts the session.** No exit 2, no `onFailure: "block"`, no network wait, no output for Claude to read. The worst case is a few milliseconds per event.
3. **It's indifferent to whether the app is running.** The spool is the buffer and replay comes for free. HTTP and sockets would need their own fallback spool anyway, and HTTP adds visible "hook error" noise when the app is closed.
4. **Order is preserved** because the hooks are synchronous, and the timestamps break ties.
5. **It avoids the sandbox.** The app has to install a plugin (or edit `~/.claude/settings.json`), run `claude`, and read a spool. That points to Developer ID distribution without App Sandbox. If the app must be sandboxed later, move the spool into an app group container. Not verified: whether newer macOS versions prompt when an unsandboxed process writes into another app's group container.

Open follow-ups for the map:

- Does a permission prompt raise a peak, or only show the pin?
- Should `/clear` and `fork` get a new anchor or inherit the old one?
- Check empirically that `/clear` changes `session_id`, and whether `AskUserQuestion` also fires `PermissionRequest`.

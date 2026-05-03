# Chorus — Agent Specification

This directory contains a complete specification for an autonomous coding agent (Claude Code, Cursor in agent mode, Devin, etc.) to build the Chorus macOS app from scratch.

The user has already had a design conversation with another model and approved the architecture. **This spec is the result of that conversation.** No further design work is needed.

## What you (the agent) should read

In order:

1. **`AGENT_SPEC.md`** — Top-level instructions, repo layout, hard rules.
2. **`00_CONTEXT.md`** — What Chorus is, dependency list, glossary.
3. **`01_PHASES.md`** — Eight execution phases, each with a Definition of Done.
4. **`02_TASK_DETAILS.md`** — APIs, gotchas, edge case table, RT-safety rules.
5. **`03_FAILURE_MODES.md`** — Known failure modes (FM-NNN). Look here when something breaks.
6. **`04_VALIDATION.md`** — Exact commands to verify each phase's DoD.
7. **`05_NON_GOALS.md`** — Things you must NOT build.

Files referenced from the spec:

- **`project.yml`** — `xcodegen` config. The agent uses this in Phase 0 to generate `Chorus.xcodeproj`.
- **`Scripts/agent_check_env.sh`** — Verifies build environment.
- **`Scripts/agent_smoke_test.sh`** — End-to-end driver lifecycle test for Phase 1 DoD.
- **`Scripts/agent_get_device_uid.swift`** — Helper used by the smoke test.
- **`Scripts/agent_audio_probe.swift`** — Plays a sine through Chorus to verify the mix path.

## What you (the agent) will produce

A working repo at the layout described in `AGENT_SPEC.md`, with:

- ~1,800 lines of Swift (app)
- ~2,300 lines of C++ (driver)
- ~10 test files
- A signed, notarized DMG ready for distribution

## What this spec deliberately does not contain

- Full source code. The previous design conversation produced a draft at ~3,000 lines, but the agent should treat that as reference, not as code to copy verbatim. The spec defines the contract; the agent writes the implementation.
- A list of "stretch features." See `05_NON_GOALS.md` — there are no stretch features in v1.
- Permissions to add dependencies. There aren't any.

## Workflow expectations

- Conventional commits: `feat(driver):`, `fix(app):`, `test:`, `chore:`, `docs:`.
- One conceptual change per commit.
- Each phase ends with a tag: `phase-0-complete`, `phase-1-complete`, etc.
- All phase DoDs verified by command output pasted into the commit message.
- No phase can be skipped or reordered.

## When to stop

Stop and ask the user (M Hadi, sync.so) if any of the conditions in the "When to stop and ask" section of `AGENT_SPEC.md` is met.

## Estimated effort

For a competent agent with full hardware access:

| Phase | Estimate |
|---|---|
| 0 — Scaffold | 30 min |
| 1 — Driver shell | 2 h |
| 2 — Single-target audio | 3 h |
| 3 — Multi-target + drift | 4 h |
| 4 — App↔driver protocol | 2 h |
| 5 — UI + discovery | 3 h |
| 6 — Edge cases | 6 h |
| 7 — Polish + notarize | 2 h |
| **Total** | **~22 h of agent time + manual verification** |

Plus ~3-5 h of user time for hardware-dependent verification (AirPods in/out of ear, sleep/wake, etc.).

# MC2 — MechCommander 2 Modern Port

A cross-platform rebuild of MechCommander 2 (FASA Interactive / Microsoft, 2001),
targeting **macOS (Apple Silicon) first**, then Linux and Windows. Based on the
2006 Microsoft shared-source release, via alariq's OpenGL port (a
single-maintainer project — see Key decisions).

See `docs/PROJECT_BRIEF.md` for vision and goals, `docs/TECHNICAL_NOTES.md` for
architecture decisions and codebase evaluation, and `docs/ROADMAP.md` for milestones.

## Current status

**M0 and M1 complete (2026-07-17): the game is playable on macOS ARM64.**
Missions load and play start-to-finish (movement, combat, win triggers,
campaign progression user-verified on Training 1 & 2). Windowed mode
(`b FullScreen = FALSE` in options.cfg) and in-game resolution switching
work; menus stay 800x600 by design, chosen resolution applies at mission
load. Resolution requests are clamped to the desktop display's bounds
(`CPrefs::applyPrefs` in `prefs.cpp`). Game dir: `~/Games/mc2-port` (built
from mc2srcdata; deployment recipe in ENGINEERING_LOG — note
`data/missions/` and `data/campaign/` must be unpacked on disk).

**M2 in progress (2026-07-31): the Vulkan backend exists and is playable.**
Both backends build from one tree — `cmake --build build` → GL, `cmake --build
build-vk` → Vulkan (MoltenVK). Mission 1 has been completed, and Mission 3 is
in progress on the vk build. **All four task-4 findings from Mission 1 are now
closed**: the black quad = cement/pavement holes (fixed); building glass =
original-engine wart; checkerboard wreck = not a bug; and the mech team-colour
flip = **upstream's `-DBGR` inverting every team colour, not a vk bug at all**
(fixed 2026-07-31 by removing the define — it reproduced on GL too, which killed
the long-standing descriptor-cache-collision theory). Later missions haven't been
swept yet, so parity is still unconfirmed. No perf pass has been done.

Two cautions that cost real time there. **A Vulkan-looking symptom is not a
Vulkan bug until GL has been checked** — one GL playthrough is free and
falsifies a whole class of theories. And **"the symptom stopped" is not "the bug
is fixed"**: the first `-DBGR` fix attempt removed the flicker with clean
instrumented proof, while leaving every mech permanently mis-coloured. Ask why
the offending code exists, not just whether the symptom is gone.

**The vk backend now runs with zero Khronos validation errors or warnings**
(task 19, 2026-07-30: per-swapchain-image render semaphores + a real draw-engine
teardown). Keep it that way — a validation run is the cheapest regression check
this port has: **`make validate`** (add `MISSION=mc2_02` to pick the mission).
Raw form, if you're not using the Makefile — note `MC2_AUTOQUIT_SECS` matters,
without it this is a fullscreen run that never exits:
`VK_LAYER_PATH=$(brew --prefix)/share/vulkan/explicit_layer.d
VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation MC2_AUTOQUIT_SECS=25
./mc2-vk -mission mc2_02`
Use `$VULKAN_SDK/share/vulkan/explicit_layer.d` instead **only if** you have the
LunarG SDK installed; on a Homebrew-only machine `VULKAN_SDK` is unset, that path
expands to `/share/vulkan/...`, and the layer is silently never loaded — a
**clean run with no layer looks exactly like a clean run with one**. Prove it
loaded with `VK_LOADER_DEBUG=layer` before trusting a zero-warning result.
One caveat it does *not* cover: destroying present-wait semaphores is
unspecified in core Vulkan and the layer only checks it under
`swapchain_maintenance1` — see `docs/bugs/2026-07-30-present-semaphore-destroy-unspecified.md`.

Next up, in `docs/CREDIT_PLAN.md` order — **task 4** effects/transparency
parity sweep (needs user playtesting; Mission 1 fully closed, later missions
unswept), **task 3's** leftover
intermittent SIGSEGV in `SoundEngine::destroy()` on shutdown, **task 10**
clang-tidy warning audit, then **task 11** the vk perf pass. Pick from the plan
rather than inventing an order.

GitHub remote is live: github.com/neybar/mechcommander2 (public, `main`
branch-protected, PR required — see ENGINEERING_LOG).

### Dev hooks

Runtime hooks (all `#ifndef FINAL`, all off unless set):

| Hook | Effect |
|---|---|
| `./mc2 -mission mc2_01` | Skip menus/logistics, quickstart lance |
| `./mc2 -assetdir <path>` / `MC2_ASSET_DIR` | Run from any CWD (see BUILDING.md) |
| `MC2_AUTOQUIT_SECS=N` | Clean quit after N secs |
| `MC2_LOAD_SAVE=<path\|1>` / `MC2_LOAD_SAVE_SECS` | Auto-load a savegame N secs into a mission, no synthetic input. A value containing `/` loads that explicit `.ims`; `1` uses `savePath/testgame.ims` |
| `MC2_DEBUG_INPUT=1` | Per-second mouse coordinate-chain dump |
| `MC2_VK_DEBUG=1` | vk draw/state logging (incl. `BADTEX`, `EXTREME-ARGB`) |
| `MC2_VK_TRACEPX="x,y"` | Log every pass whose triangles cover that pixel |
| `MC2_VK_RIALOG="x,y"` | Log indexed draws whose bbox covers that pixel |
| `MC2_VERTDUMP=<path>` / `_AT_SECS` | One-frame terrain vertex dump, for GL-vs-vk diffing |
| `MC2_FOG_DEBUG=1` | Fog-bake dump |
| `MC2_VK_NO_DSET_CACHE=1` | Disable the descriptor-set cache |
| `MC2_VK_CAPTURE_AT_SECS=N` / `MC2_VK_CAPTURE_FILE` | Write a Metal `.gputrace` headlessly (also needs `METAL_CAPTURE_ENABLED=1`) |

**`tools/vkprobe/run.sh`** wraps launch → settle → capture → clean-quit for
headless repros (`--save`, `--capture screenshot|gputrace|log`, `--at/--quit`,
`--bin` for GL vs vk). **`--play`** hands the session to a human instead — no
autoquit, no force-kill — for bugs that need camera work no dev hook can drive
(the task-4 paint flip needed LOD transitions, i.e. someone panning). It passes through any exported `MC2_*`, so check
`env | grep MC2_` before a capture that matters — a stale export will silently
change the result. Archived repro saves live in `docs/bugs/saves/`; load them
**by explicit path**, never by copying over the user's live quicksave.

## Key decisions (context for all work)

- **Base codebase:** fork of [alariq/mc2](https://github.com/alariq/mc2),
  which already replaced DirectX with OpenGL and runs on Windows/Linux
  64-bit with SDL2 + CMake. Note it is one person's work, not a "community
  port" — there is no community behind it, and no guarantee of continued
  upstream development. That fragility was a foundational motivation for
  forking it as an independent base rather than depending on it.
- **Graphics:** port the renderer to **Vulkan**, using **MoltenVK** on macOS.
  OpenGL is deprecated on macOS; Vulkan gives one modern backend for all three
  platforms. Interim: macOS's OpenGL 4.1 may be used to get a first boot before
  the Vulkan port lands.
- **Language/build:** C++ modernized incrementally, CMake, out-of-source builds.
- **Assets are user-provided, never committed.** The engine must load assets
  from a user-supplied directory (retail install or Microsoft's shared-source
  asset set). No copyrighted game data in this repo, ever — including in tests.
- **Modding matters.** Two decades of community content exists (see
  moddb.com/games/mech-commander-2). Don't break compatibility with existing
  mod formats without a documented reason.

## Licensing constraints (read before adding code)

- Original engine code: Microsoft **Shared Source Limited Permissive License**
  (non-commercial). This project is and stays free.
- New code in the alariq port and this project: **GPL v3**.
- **Do not submit code from this repo upstream to alariq/mc2** — that project
  prohibits AI-generated contributions. We are an independent downstream fork;
  credit upstream prominently, never push our patches to them.

## Workflow

- Claude drives implementation; the user (jalance) reviews. Explain non-obvious
  changes in terms of what they do to the game/engine, not just the code.
- Dev machine: Apple Silicon Mac. The original code assumes x86/little-endian
  and 32-bit-era Windows idioms — treat alignment, `long` size, and pointer
  truncation bugs as expected hazards on ARM64.
- GitHub remote `origin`: github.com/neybar/mechcommander2 (public). Commit in
  small, buildable increments.
- **Work on feature branches, not main, no exceptions** (`fix/...`,
  `feat/...`, `docs/...`, `m1/...`). `main` is branch-protected with admin
  enforcement on — GitHub rejects direct pushes even for docs-only changes,
  so there's no "docs-only can go straight to main" shortcut anymore. Merge
  via PR only after the user has seen the result working (or reviewed the
  diff for non-runnable changes). Never rebase/amend anything already merged
  to main.
- No `upstream` remote (alariq/mc2) — removed per user request; see
  Key decisions for why we don't push patches there anyway.
- Keep an engineering log at `docs/ENGINEERING_LOG.md` (practice borrowed from
  the Generals Mac port that inspired this project): one entry per significant
  bug hunt or porting battle — symptom, cause, fix. Append entries as part of
  the work, not after the fact.
- **Documentation is not optional and not deferrable — be hyper-vigilant.**
  Every finding, refutation, and fix gets written down while it is fresh, by
  the session that produced it. The docs are the only memory this project
  has between sessions; a gap in them costs a future session real hours.
- **Close out the docs at the END of the session that did the work, never at
  the start of the next one.** Before a session wraps — and before handing
  off, switching tasks, or going quiet — every finding it produced or
  resolved must already be recorded and every status it invalidated already
  corrected. Deferring that to "next session" is what produced PR #11: the
  black-quad finding was fixed on 2026-07-27 but stayed listed as open with
  two refuted theories attached, so the next session opened by re-reading a
  solved bug as live work. A session that ends with stale docs has not
  finished. In particular:
  - If a hunt **renames itself** mid-flight (the black quad became "cement
    holes"), close the original entry under its **original name** too, or
    the next reader won't connect them.
  - If a finding is dismissed as **not a bug**, record that verdict and who
    made the call — an unrecorded dismissal reads as still-open.
- **Updating the docs is part of the work, not a separate favour to ask about.**
  Ship doc changes in the same PR as the change that made them true, without
  being prompted:
  - `CLAUDE.md` "Current status" whenever the milestone, build layout, dev-hook
    list, or what's-next changes. A stale status here misleads every future
    session, so treat it as the highest-value file in the repo.
  - `docs/ENGINEERING_LOG.md` for the symptom → cause → fix of anything
    non-obvious, **including refuted hypotheses** — knowing what was ruled out,
    and on what evidence, is what stops the next session re-running it.
  - `docs/CREDIT_PLAN.md` when a task starts, finishes, or a new one is found.
    Check for duplicate task numbers after any merge.
  - `docs/bugs/<date>-<slug>.md` for a bug worth investigating later, even one
    you aren't fixing now. Note whether it reproduces on **both** backends.
  - When a conclusion turns out to be wrong, **correct the doc that recorded
    it** and say why it was wrong. A confidently-worded bad conclusion costs
    more than no conclusion — see the 2026-07-27 pavement-holes entry.
- Prefer minimal diffs against the vendored base code; keep our changes
  separable from upstream's so provenance stays clear.
- **Project-local agents** live in `.claude/agents/` (both read-only — they
  report, you apply):
  - `mc2-review` (Opus) — checks a diff against this port's own hazard classes:
    LP64/ARM64 truncation, non-virtual dispatch, GL-vs-vk divergence, vk object
    lifetime, wart-vs-regression provenance, asset/licensing leaks, doc
    close-out. Deliberately does **not** re-report clang-tidy findings (the
    pre-push hook covers those) or open the task-10 backlog. Use on
    engine/renderer diffs before asking for review.
  - `mc2-docs` (Sonnet) — audits docs for drift: claims that no longer match the
    code, drifted `file:line` citations, the dev-hook table vs actual
    `getenv("MC2_*")` calls, cross-file disagreement, and superseded conclusions
    still worded as live. Use before opening a PR and at session close-out.

## Build

A top-level `Makefile` wraps the usual sequences — `make help` lists them,
`make doctor` reports toolchain/dependency/game-dir state and is the fastest
first move when something is broken on a new machine.

| | |
|---|---|
| `make deps` | Homebrew prerequisites (`deps-gl` / `deps-vk` / `deps-dev`) |
| `make build` / `make vk` / `make all` | → `build/mc2`, `build-vk/mc2` |
| `make install` / `install-vk` | deploy into `$(GAMEDIR)`, default `~/Games/mc2-port` |
| `make run` / `run-vk` / `smoke` | launch from the game dir (`MISSION=mc2_03` to pick) |
| `make validate` | the vk validation-layer run |

Underneath it is still just `cmake -B build && cmake --build build -j8` →
`build/mc2`; the Makefile adds nothing CMake can't do, it just stops the deploy
and run steps from living only in prose. Prereqs, the game-data layout and
troubleshooting are in BUILDING.md.

**GL stays the default backend** until task 4's parity sweep is clean across all
missions and task 11 shows vk ≥ GL on frame time; that's the criterion for
flipping it, recorded so the switch is a decision rather than a drift.

When adding/porting code, watch for the Darwin traps catalogued in
docs/ENGINEERING_LOG.md — especially `unsigned long` vs `uint64_t` overload
identity and `<malloc.h>`.

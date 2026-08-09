# Building and running

This project builds with CMake. A top-level `Makefile` wraps the common
sequences (dependencies, build, deploy, run) so they don't have to be
re-derived from prose — `make help` lists everything. Every target is a thin
wrapper; the equivalent raw commands are shown throughout, and nothing here
*requires* using `make`.

## Quick start (macOS, Apple Silicon — the primary target)

```sh
make deps            # Homebrew prerequisites
make build           # GL backend  -> build/mc2
make install         # deploy into ~/Games/mc2-port
make run             # play
```

`make doctor` reports the state of everything below — toolchain versions, which
dependencies are missing, which backends are built, and whether the game
directory has what it needs. **Run it first when something doesn't work**; it
usually names the problem outright.

Two things the quick start assumes, both covered in detail further down:

- You have a **game directory** with the game's data in it. Assets are
  user-provided and never shipped in this repo — see [Game data](#game-data).
- The default game directory is `~/Games/mc2-port`. Override it per-invocation
  with `make install GAMEDIR=/path/to/game`, or export `GAMEDIR` in your shell.

### Verified configuration

Last verified 2026-08-08 on macOS 26.6.1 (Tahoe), Apple Silicon, Apple clang
21.0.0, CMake 4.3.2 — clean from-scratch build of both backends, both playable.

## Prerequisites

`make deps` installs all of these. Individually: `make deps-gl`, `make deps-vk`,
`make deps-dev`.

| Formula | Needed for | Notes |
|---|---|---|
| `cmake` | everything | |
| `sdl2` | everything | Homebrew now resolves this to **`sdl2-compat`** (the SDL2 API implemented over SDL3). That's fine and is what the verified build uses. |
| `sdl2_mixer` | audio | |
| `sdl2_ttf` | `text_tool` | |
| `glew` | GL backend | |
| `molten-vk` | Vulkan backend | Vulkan-over-Metal. |
| `vulkan-headers`, `vulkan-loader` | Vulkan backend | |
| `vulkan-validationlayers` | renderer work | Not needed to play. See [Validation](#vulkan-validation). |
| `llvm` | `clang-tidy` in the pre-push hook | Keg-only, so not on `PATH` by default. |

zlib and OpenGL come from the macOS SDK. OpenGL is deprecated-but-present,
which is why the Vulkan backend exists.

## Building

```sh
make build     # GL      -> build/mc2       (cmake -B build; cmake --build build -j8)
make vk        # Vulkan  -> build-vk/mc2    (cmake -B build-vk -DMC2_RENDERER=VULKAN; ...)
make all       # both
```

`JOBS` sets the parallelism (default 8): `make build JOBS=16`.

Both configurations produce an executable named `mc2`, so they must live in
separate build directories. `MC2_RENDERER` picks which
`GameOS/gameos/render*/` implementation is compiled in; everything above the
`gos_*` API is backend-agnostic.

Besides `mc2`, the build produces the `viewer`, the asset tools (`makefst`,
`makersp`, `pak`, `aseconv`), `text_tool` (GL builds only — it calls GL
directly), and `out/res/libmc2res_64.dylib`, the replacement for the game's
resource DLL.

### Which backend should I build?

**GL is the default because it is the backend with confirmed parity today**, not
because it is better. Vulkan is playable and runs clean under validation, but
its parity sweep is complete only through Mission 1 and it has had no
performance pass (tasks 4 and 11 in `docs/CREDIT_PLAN.md`).

GL also earns its keep as a debugging tool: this port has a hard rule that a
Vulkan-looking symptom is not a Vulkan bug until GL has been checked. Keeping
both built makes that check free.

Vulkan is the long-term target — macOS OpenGL is frozen at 4.1 and deprecated,
and Vulkan is one backend across macOS, Linux and Windows instead of two
forever. **It becomes the default when task 4's parity sweep is clean across all
missions and task 11 shows vk ≥ GL on frame time.** The extra Vulkan build
dependencies are a build-from-source cost only; a packaged release embeds
MoltenVK (task 14), so players won't install Vulkan anything.

## Game data

**Assets are user-provided and never committed to this repo** — supply them
from a retail MechCommander 2 install or Microsoft's shared-source asset
release (`mc2srcdata`). See `docs/PROJECT_BRIEF.md` for the policy.

A working game directory contains:

| Item | What it is |
|---|---|
| `data/` | the bulk game data (`objects/`, `sound/`, `textures/`, `movies/`, …) |
| `data/missions/`, `data/campaign/` | **must be unpacked on disk** — see below |
| `assets/` | UI fonts and graphics (`.bmp` / `.glyph`) |
| 8 fast-file archives | `art.fst`, `camera.fst`, `effect.fst`, `insignia.fst`, `misc.fst`, `mission.fst`, `textures.fst`, `tgl.fst` |
| `*.cfg` | `options.cfg`, `system.cfg`, `prefs.cfg` and the `*prefs*.cfg` presets |
| `testtxm.tga` | test texture the engine expects at startup |
| `shaders/` | deployed from this repo by `make install` |
| `mc2`, `libmc2res_64.dylib` | deployed from this repo by `make install` |

### Why `data/missions/` has to be on disk

The mission browser (`MPLoadMap::seedDialog`) enumerates `data/missions/*.fit`
with `FindFirstFile`, and the port emulates that with a plain `scandir` of the
real filesystem — **files inside an `.fst` archive are invisible to it**, so a
game dir with only the FSTs shows an empty Solo Mission list. Retail worked
because the installer wrote `data\missions\` to disk (Win32's real
`FindFirstFile` can't see into FSTs either — that is also how mission mods drop
in).

Unpack them with the `makefst` tool this repo builds:

```sh
build/out/data_tools/makefst -d -f mission.fst -p <outdir>   # nests under <outdir>/mission.fst/
```

then copy the resulting `data/missions/` (~36 MB, 180 files) and
`data/campaign/` into the game directory.

File precedence is disk-first (`File::open` tries `_open` before
`FastFileFind`), so on-disk missions override the FST copies — which preserves
retail modding behaviour.

> **TODO** — building a game directory from a retail install or the
> shared-source data set is still manual. Scripting it as `make gamedir
> SRCDATA=…`, accepting either a directory or an archive, is **task 20** in
> `docs/CREDIT_PLAN.md`.

## Deploying and running

```sh
make install       # GL binary + resource dylib + shaders -> $(GAMEDIR)/mc2
make install-vk    # same, deployed as $(GAMEDIR)/mc2-vk
make install-all   # both
```

The convention of deploying the Vulkan build as **`mc2-vk`** alongside the GL
`mc2` is assumed by the docs, the engineering log and `tools/vkprobe/run.sh`.

`make install` refuses to write into a directory that has no `data/`
subdirectory, on the grounds that such a directory is not a game dir and the
target is probably wrong.

```sh
make run           # GL
make run-vk        # Vulkan
make smoke         # GL, auto-quits after QUIT_SECS (default 25)
make smoke-vk      # Vulkan, same
```

`MISSION=mc2_03 make run` picks the quickstart mission (default `mc2_01`).

**The run targets `cd` into the game directory first, and that is load-bearing.**
The engine resolves `data/`, `shaders/` and `./libmc2res_64.dylib` relative to
its working directory. To run a build from somewhere else, point it at the
assets explicitly:

```sh
build/mc2 -assetdir ~/Games/mc2-port
MC2_ASSET_DIR=~/Games/mc2-port build/mc2      # -assetdir wins if both are set
```

If the directory doesn't exist or has no `data/` subdirectory, mc2 explains
what's wrong and exits instead of launching into a broken state.

**`make run` goes fullscreen** unless the game dir's `options.cfg` has
`b FullScreen = FALSE`, and a fullscreen run with no auto-quit has no way out
but the in-game menu. Use `make smoke` for unattended checks. `CLAUDE.md` has
the full dev-hook table (`MC2_AUTOQUIT_SECS`, `MC2_LOAD_SAVE`, the vk debug
hooks, …).

### Shaders

Shaders are **pre-compiled SPIR-V checked into the repo** (`shaders/vk/*.spv`,
built from the GLSL beside them with `glslc`); there is no shader compile step
in CMake. The game loads them as `shaders/vk/<name>.spv` **relative to its
working directory**, so `shaders/` has to be present in the game dir next to
`data/`. A stale or missing `.spv` there makes the renderer fail to initialise
and draws become no-ops — `make install` re-syncs them on every deploy for
exactly this reason.

## Vulkan validation

The vk backend is expected to run with **zero** Khronos validation errors or
warnings, so any output is a regression. This is the cheapest regression check
the port has:

```sh
make validate            # or: make validate MISSION=mc2_02 QUIT_SECS=25
```

That resolves the layer manifest from `$VULKAN_SDK` if you have the LunarG SDK
installed, and otherwise from Homebrew's `vulkan-validationlayers`
(`$(brew --prefix)/share/vulkan/explicit_layer.d`) — **no LunarG SDK is
required**, and `VULKAN_SDK` being unset is normal on a Homebrew setup. The
raw form:

```sh
cd ~/Games/mc2-port
VK_LAYER_PATH=$(brew --prefix)/share/vulkan/explicit_layer.d \
  VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  MC2_AUTOQUIT_SECS=25 ./mc2-vk -mission mc2_01
```

If you want to be sure the layer actually loaded rather than trusting a silent
run, add `VK_LOADER_DEBUG=layer` and look for `Insert instance layer
"VK_LAYER_KHRONOS_validation"`. A clean run only means something if the layer
was there.

One caveat validation does *not* cover: destroying present-wait semaphores is
unspecified in core Vulkan and the layer only checks it under
`swapchain_maintenance1` — see
`docs/bugs/2026-07-30-present-semaphore-destroy-unspecified.md`.

## Troubleshooting

Start with `make doctor`.

| Symptom | Cause | Fix |
|---|---|---|
| `dyld: Library not loaded: …libSDL2…` | Homebrew dependencies missing | `make deps` |
| `Error loading ResourseDLL (mc2res)` | `libmc2res_64.dylib` isn't in the game dir, or you launched from the wrong CWD | `make install`, and launch via `make run` |
| Solo Mission list is empty | `data/missions/` only exists inside `mission.fst` | unpack it — see [Game data](#game-data) |
| Renderer initialises but nothing draws (vk) | stale or missing `shaders/vk/*.spv` in the game dir | `make install-vk` |
| `make validate` says no validation layers | `vulkan-validationlayers` not installed | `make deps-dev` |
| Build fails after moving machines | `build/` holds another machine's CMake cache and objects | `make distclean && make all` |
| A capture or repro gives an unexpected result | a stale `MC2_*` export in your shell silently changed it | `env \| grep MC2_` |

## Linux

Should build the same way with distro packages for SDL2, SDL2_mixer, SDL2_ttf,
GLEW, zlib (this is upstream alariq/mc2's home platform).

The `deps*` targets are Homebrew-only and refuse to run elsewhere. The
`build`/`install`/`run` targets are written to be portable — `install` picks the
resource-library suffix from `uname` (`.dylib` on Darwin, `.so` elsewhere), matching
the platform-conditional `dlopen` name in `code/mechcmd2.cpp` — but **none of
this has been executed on Linux yet**, so treat it as intended-portable rather
than verified. Same for the fork as a whole.

## Windows

See `BUILD-WIN.md` (upstream's instructions). Not yet re-verified in this
fork — note it references `3rdparty.zip`, which this fork removed as dead
weight (unused Windows prebuilt binaries, see ENGINEERING_LOG.md); get it
from alariq's upstream repo if reviving the old `.vcproj` path.

## Git hooks

```sh
make hooks     # git config core.hooksPath tools/hooks
```

Build check plus advisory `clang-tidy` on push — see `tools/hooks/README.md`.

# MC2 — convenience wrapper around the CMake build.
#
# This Makefile does not build anything itself; it drives CMake and encodes the
# deploy/run steps that were previously prose scattered across BUILDING.md and
# docs/ENGINEERING_LOG.md. Everything here is equally doable by hand — see
# BUILDING.md for the underlying commands.
#
#   make help        list targets
#   make doctor      report what's installed / missing / deployed
#   make deps        install prerequisites (Homebrew, macOS)
#   make build       build the GL backend      -> build/mc2
#   make vk          build the Vulkan backend  -> build-vk/mc2
#   make install     deploy the GL build       -> $(GAMEDIR)/mc2
#   make run         play it
#
# GL is the default backend because it is the one with confirmed parity today.
# Vulkan is the long-term target (macOS OpenGL is deprecated and frozen at 4.1),
# and it becomes the default once task 4's parity sweep is clean across all
# missions and task 11 shows vk >= GL on frame time. See CLAUDE.md.

SHELL := /bin/bash
.DEFAULT_GOAL := help

# --- knobs -------------------------------------------------------------------
# Override on the command line: make install GAMEDIR=~/Games/other
GAMEDIR   ?= $(HOME)/Games/mc2-port
JOBS      ?= 8
MISSION   ?= mc2_01
QUIT_SECS ?= 25

BUILD_GL := build
BUILD_VK := build-vk

# Where the resource DLL replacement lands. The game dlopen()s it relative to
# its working directory, so it has to sit in the game dir next to the binary —
# and the name is platform-conditional in the engine (code/mechcmd2.cpp:
# libmc2res_64.dylib under __APPLE__, .so elsewhere), which CMake's default
# SHARED suffix already matches.
RESLIB_EXT := $(if $(filter Darwin,$(shell uname -s)),dylib,so)
RESLIB     := out/res/libmc2res_64.$(RESLIB_EXT)

BREW_PREFIX := $(shell brew --prefix 2>/dev/null)

DEPS_GL  := cmake sdl2 sdl2_mixer sdl2_ttf glew
DEPS_VK  := molten-vk vulkan-headers vulkan-loader
DEPS_DEV := vulkan-validationlayers llvm

# The Khronos validation layer manifest: the LunarG SDK if one is installed,
# otherwise Homebrew's vulkan-validationlayers.
VK_LAYER_DIR := $(if $(VULKAN_SDK),$(VULKAN_SDK)/share/vulkan/explicit_layer.d,$(BREW_PREFIX)/share/vulkan/explicit_layer.d)

# --- helpers -----------------------------------------------------------------
# Install only the Homebrew formulae that are actually missing, so re-running
# `make deps` is quiet and fast.
define brew_ensure
	@if [ "$$(uname -s)" != "Darwin" ]; then \
	  echo "make: this target is macOS/Homebrew only; see BUILDING.md for Linux"; exit 1; fi
	@command -v brew >/dev/null 2>&1 || { \
	  echo "make: Homebrew not found — install it from https://brew.sh"; exit 1; }
	@missing=""; \
	for f in $(1); do \
	  brew list --versions "$$f" >/dev/null 2>&1 || missing="$$missing $$f"; \
	done; \
	if [ -z "$$missing" ]; then \
	  echo "  already installed:$(patsubst %, %,$(1))"; \
	else \
	  echo "  installing:$$missing"; \
	  brew install $$missing; \
	fi
endef

# Refuse to deploy into or run from something that isn't a game dir. Assets are
# user-provided and never in this repo (see CLAUDE.md), so a missing data/ means
# the target dir is wrong, not that a build step failed.
#
# This is its own target rather than an inline check so it can be listed as the
# FIRST prerequisite of install/run — catching a bad GAMEDIR up front instead of
# after a full build has already been spent on it.
.PHONY: check-gamedir
check-gamedir:
	@if [ ! -d "$(GAMEDIR)/data" ]; then \
	  echo "make: $(GAMEDIR) has no data/ subdirectory — that isn't a game dir."; \
	  echo "      Point GAMEDIR at your asset install:"; \
	  echo "          make <target> GAMEDIR=/path/to/game"; \
	  echo "      See BUILDING.md 'Game data' for how to build one."; \
	  exit 1; fi

# --- help --------------------------------------------------------------------
.PHONY: help
help:
	@echo "MC2 build wrapper.  GAMEDIR=$(GAMEDIR)"
	@echo
	@echo "  setup"
	@echo "    doctor        report toolchain, dependencies and deploy state"
	@echo "    deps          install all prerequisites (GL + Vulkan + dev tools)"
	@echo "    deps-gl       just the GL backend prerequisites"
	@echo "    deps-vk       just the Vulkan/MoltenVK prerequisites"
	@echo "    deps-dev      validation layers + clang-tidy (for renderer work)"
	@echo "    hooks         enable the versioned git hooks for this clone"
	@echo
	@echo "  build"
	@echo "    build         GL backend      -> $(BUILD_GL)/mc2      (default backend)"
	@echo "    vk            Vulkan backend  -> $(BUILD_VK)/mc2"
	@echo "    all           both backends"
	@echo "    configure     re-run cmake configure (usually automatic)"
	@echo "    clean         remove build outputs, keep the cmake cache"
	@echo "    distclean     remove $(BUILD_GL)/ and $(BUILD_VK)/ entirely"
	@echo
	@echo "  deploy + run   (into GAMEDIR — override with GAMEDIR=/path)"
	@echo "    install       GL binary + resource dylib + shaders"
	@echo "    install-vk    same, deployed as mc2-vk"
	@echo "    install-all   both"
	@echo "    run           launch the GL build"
	@echo "    run-vk        launch the Vulkan build"
	@echo "    smoke         launch, auto-quit after QUIT_SECS=$(QUIT_SECS)s, GL"
	@echo "    smoke-vk      same on Vulkan"
	@echo "    validate      Vulkan run under the Khronos validation layer"
	@echo
	@echo "  MISSION=$(MISSION) selects the quickstart mission for run/smoke/validate."
	@echo "  run/smoke go fullscreen unless options.cfg has 'b FullScreen = FALSE'."

# --- doctor ------------------------------------------------------------------
.PHONY: doctor
doctor:
	@echo "== toolchain =="
	@printf "  %-24s %s\n" "macOS" "$$(sw_vers -productVersion 2>/dev/null) $$(uname -m)"
	@printf "  %-24s %s\n" "clang" "$$(clang --version 2>/dev/null | head -1)"
	@printf "  %-24s %s\n" "cmake" "$$(cmake --version 2>/dev/null | head -1)"
	@echo "== dependencies =="
	@for f in $(DEPS_GL) $(DEPS_VK) $(DEPS_DEV); do \
	  v=$$(brew list --versions "$$f" 2>/dev/null); \
	  if [ -n "$$v" ]; then printf "  %-24s %s\n" "$$f" "$${v#$$f }"; \
	  else printf "  %-24s MISSING\n" "$$f"; fi; \
	done
	@echo "== vulkan =="
	@printf "  %-24s %s\n" "VULKAN_SDK" "$${VULKAN_SDK:-(unset — using Homebrew)}"
	@if [ -d "$(VK_LAYER_DIR)" ]; then printf "  %-24s %s\n" "validation layers" "$(VK_LAYER_DIR)"; \
	  else printf "  %-24s %s\n" "validation layers" "MISSING (make deps-dev)"; fi
	@echo "== builds =="
	@for d in $(BUILD_GL) $(BUILD_VK); do \
	  if [ -x "$$d/mc2" ]; then printf "  %-24s %s\n" "$$d/mc2" "$$(date -r $$d/mc2 '+%Y-%m-%d %H:%M')"; \
	  else printf "  %-24s not built\n" "$$d/mc2"; fi; \
	done
	@echo "== game dir: $(GAMEDIR) =="
	@if [ ! -d "$(GAMEDIR)" ]; then echo "  MISSING"; else \
	  for f in data data/missions data/campaign shaders mc2 mc2-vk libmc2res_64.dylib; do \
	    if [ -e "$(GAMEDIR)/$$f" ]; then printf "  %-24s ok\n" "$$f"; \
	    else printf "  %-24s MISSING\n" "$$f"; fi; \
	  done; fi

# --- dependencies ------------------------------------------------------------
.PHONY: deps deps-gl deps-vk deps-dev
deps: deps-gl deps-vk deps-dev

deps-gl:
	@echo "== GL backend prerequisites =="
	$(call brew_ensure,$(DEPS_GL))

deps-vk:
	@echo "== Vulkan/MoltenVK prerequisites =="
	$(call brew_ensure,$(DEPS_VK))

deps-dev:
	@echo "== dev tools (validation layers, clang-tidy) =="
	$(call brew_ensure,$(DEPS_DEV))

.PHONY: hooks
hooks:
	git config core.hooksPath tools/hooks
	@echo "git hooks enabled from tools/hooks (see tools/hooks/README.md)"

# --- configure + build -------------------------------------------------------
$(BUILD_GL)/CMakeCache.txt:
	cmake -B $(BUILD_GL)

$(BUILD_VK)/CMakeCache.txt:
	cmake -B $(BUILD_VK) -DMC2_RENDERER=VULKAN

.PHONY: configure configure-vk
configure:
	cmake -B $(BUILD_GL)

configure-vk:
	cmake -B $(BUILD_VK) -DMC2_RENDERER=VULKAN

.PHONY: build gl vk all
build gl: $(BUILD_GL)/CMakeCache.txt
	cmake --build $(BUILD_GL) -j$(JOBS)

vk: $(BUILD_VK)/CMakeCache.txt
	cmake --build $(BUILD_VK) -j$(JOBS)

all: build vk

.PHONY: clean distclean
clean:
	@for d in $(BUILD_GL) $(BUILD_VK); do \
	  if [ -d "$$d" ]; then echo "cleaning $$d"; cmake --build "$$d" --target clean; \
	  else echo "skipping $$d (not configured)"; fi; \
	done

distclean:
	rm -rf $(BUILD_GL) $(BUILD_VK)
	@echo "removed $(BUILD_GL)/ and $(BUILD_VK)/ — next build reconfigures from scratch"

# --- deploy ------------------------------------------------------------------
# Shaders: GL loads its GLSL at runtime, vk loads pre-compiled shaders/vk/*.spv
# (there is no shader compile step in CMake — the .spv are checked in). The vk
# GLSL sources are excluded because only the .spv are read at runtime.
.PHONY: install-shaders
install-shaders: check-gamedir
	@mkdir -p "$(GAMEDIR)/shaders"
	rsync -a --exclude='vk/*.glsl' --exclude='vk/*.vert' --exclude='vk/*.frag' \
	  shaders/ "$(GAMEDIR)/shaders/"

.PHONY: install install-vk install-all
install: check-gamedir build install-shaders
	cp $(BUILD_GL)/mc2 "$(GAMEDIR)/mc2"
	cp $(BUILD_GL)/$(RESLIB) "$(GAMEDIR)/"
	@echo "deployed GL build -> $(GAMEDIR)/mc2"

install-vk: check-gamedir vk install-shaders
	cp $(BUILD_VK)/mc2 "$(GAMEDIR)/mc2-vk"
	cp $(BUILD_VK)/$(RESLIB) "$(GAMEDIR)/"
	@echo "deployed Vulkan build -> $(GAMEDIR)/mc2-vk"

install-all: install install-vk

# --- run ---------------------------------------------------------------------
# All of these cd into the game dir: the engine resolves data/, shaders/ and
# ./libmc2res_64.dylib relative to its working directory.
.PHONY: run run-vk smoke smoke-vk validate
run: check-gamedir
	cd "$(GAMEDIR)" && ./mc2 -mission $(MISSION)

run-vk: check-gamedir
	cd "$(GAMEDIR)" && ./mc2-vk -mission $(MISSION)

smoke: check-gamedir
	cd "$(GAMEDIR)" && MC2_AUTOQUIT_SECS=$(QUIT_SECS) ./mc2 -mission $(MISSION)

smoke-vk: check-gamedir
	cd "$(GAMEDIR)" && MC2_AUTOQUIT_SECS=$(QUIT_SECS) ./mc2-vk -mission $(MISSION)

# The vk backend is expected to run with ZERO validation errors or warnings —
# any output here is a regression (CLAUDE.md, task 19). Add VK_LOADER_DEBUG=layer
# if you need to prove the layer loaded — a clean run with no layer looks
# identical to a clean run with one.
validate: check-gamedir
	@[ -d "$(VK_LAYER_DIR)" ] || { \
	  echo "make: no validation layers at $(VK_LAYER_DIR) — run 'make deps-dev'"; exit 1; }
	cd "$(GAMEDIR)" && \
	  VK_LAYER_PATH="$(VK_LAYER_DIR)" \
	  VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
	  MC2_AUTOQUIT_SECS=$(QUIT_SECS) ./mc2-vk -mission $(MISSION)

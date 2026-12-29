## black-parrot-tools: builds the open-source tools BlackParrot uses.
##
## Each tool is a submodule. A tool's build is stamped with its submodule SHA
## and a hash of its patches (patches/<tool>/*.patch), so bumping a submodule
## or editing a patch rebuilds it. Patched tools build from a scratch clone in
## $(BP_WORK_DIR)/<tool>/src, so submodule checkouts are never modified.

# Apple's /usr/bin/make is GNU make 3.81; Homebrew's make installs as gmake
ifeq ($(filter 4.% 5.%,$(MAKE_VERSION)),)
$(error GNU make 4 or newer is required (this is $(MAKE_VERSION)); on macOS, run gmake)
endif

SHELL        := /bin/bash
.SHELLFLAGS  := -eo pipefail -c
.DEFAULT_GOAL := help

TOP := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

# When this repo is a submodule of a meta-repo, install next to it
SUPERPROJECT := $(shell git -C $(TOP) rev-parse --show-superproject-working-tree 2>/dev/null)

export BP_DIR         ?= $(TOP)
export BP_WORK_DIR    ?= $(BP_DIR)/work
export BP_INSTALL_DIR ?= $(if $(SUPERPROJECT),$(SUPERPROJECT)/install,$(BP_DIR)/install)

BP_BIN_DIR   := $(BP_INSTALL_DIR)/bin
BP_STAMP_DIR := $(BP_INSTALL_DIR)/touchfiles
BP_PATCH_DIR := $(BP_DIR)/patches

PYTHON ?= $(if $(shell command -v python3),python3,python)
JOBS   ?= $(shell nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)
SHA1   := $(if $(shell command -v sha1sum),sha1sum,shasum)

# Linker flags for release builds (Apple's linker has its own spelling)
ifeq ($(shell uname -s),Darwin)
LINK_STRIP ?= -Wl,-dead_strip
ORIGIN_RPATH := @loader_path
# Plugins (EQY) call functions that Yosys itself doesn't use. -dead_strip removes
# those from the program, and the plugin then crashes calling address 0.
_build.yosys: LINK_STRIP :=

# macOS: dependencies come from docker/Brewfile. Apple's bison, flex and java
# are too old or stubs, and Homebrew keeps these packages off the default
# search paths, so put them first.
HOMEBREW_PREFIX ?= $(shell brew --prefix 2>/dev/null)
ifneq ($(HOMEBREW_PREFIX),)
brew_opt := $(HOMEBREW_PREFIX)/opt
export PATH := $(brew_opt)/bison/bin:$(brew_opt)/flex/bin:$(brew_opt)/openjdk/bin:$(PATH)
export CPATH := $(brew_opt)/flex/include:$(HOMEBREW_PREFIX)/include$(if $(CPATH),:$(CPATH))
export LIBRARY_PATH := $(HOMEBREW_PREFIX)/lib$(if $(LIBRARY_PATH),:$(LIBRARY_PATH))
export CMAKE_PREFIX_PATH := $(subst $(eval) ,:,$(addprefix $(brew_opt)/,readline libffi tcl-tk flex))$(if $(CMAKE_PREFIX_PATH),:$(CMAKE_PREFIX_PATH))
endif
else
LINK_STRIP ?= -s -Wl,--gc-sections
ORIGIN_RPATH := $$ORIGIN
endif

TOOLS := verilator surelog yosys axe bsg_sv2v bsg_fakeram sby eqy kepler-formal

# submodule directory for each tool
dir.verilator     := verilator
dir.surelog       := Surelog
dir.yosys         := yosys
dir.axe           := axe
dir.bsg_sv2v      := bsg_sv2v
dir.bsg_fakeram   := bsg_fakeram
dir.sby           := sby
dir.eqy           := eqy
dir.kepler-formal := kepler-formal

# tools a tool is compiled against: they are built first, and a tool is rebuilt
# when one of them changes (EQY's plugins only load into the Yosys they were
# built with)
deps.eqy := yosys

# build stamp key: <submodule sha in the index>[-<patch hash>][-<hash of deps' keys>]
sha     = $(shell git -C $(TOP) ls-files -s $(dir.$(1)) | cut -d' ' -f2)
patches = $(sort $(wildcard $(BP_PATCH_DIR)/$(dir.$(1))/*.patch))
own_key = $(call sha,$(1))$(if $(call patches,$(1)),-$(shell cat $(call patches,$(1)) | $(SHA1) | cut -c1-12))
key     = $(call own_key,$(1))$(if $(deps.$(1)),-$(shell echo $(foreach d,$(deps.$(1)),$(call own_key,$(d))) | $(SHA1) | cut -c1-12))
stamp   = $(BP_STAMP_DIR)/$(1).build.$(call key,$(1))

##########################################################
## Top-level targets
##########################################################

.PHONY: help tools_lite tools tools_bsg tools_lec checkout clean

help: ## lists targets
	@grep -hE '^[^#[:space:]].*:.*## ' $(MAKEFILE_LIST) \
		| sed -E 's/^\$$\(addprefix ([a-z]+)\.,\$$\(TOOLS\)\): [a-z]+\.%/\1.<tool>/' \
		| awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

tools_lite: ## builds the minimal simulation tools (verilator)
tools_lite: build.verilator
	@$(MAKE) strip

tools: ## builds the standard tools
tools: tools_lite build.surelog build.yosys build.axe build.sby build.eqy
	@$(MAKE) strip

tools_bsg: ## builds the standard tools plus BSG tools (bsg_sv2v, bsg_fakeram)
tools_bsg: tools build.bsg_sv2v build.bsg_fakeram
	@$(MAKE) strip

tools_lec: ## builds the logic equivalence checkers (yosys, sby, eqy, kepler-formal)
tools_lec: build.yosys build.sby build.eqy build.kepler-formal
	@$(MAKE) strip

checkout: ## checks out every tool submodule
checkout: $(addprefix checkout.,$(TOOLS))

clean: ## removes the work and install directories
	rm -rf $(BP_WORK_DIR) $(BP_INSTALL_DIR)

##########################################################
## Per-tool targets: checkout.<tool>, build.<tool>, rebuild.<tool>, clean.<tool>
##########################################################

.PHONY: $(foreach t,$(TOOLS),checkout.$(t) build.$(t) rebuild.$(t) clean.$(t)) strip

$(addprefix checkout.,$(TOOLS)): checkout.%: ## checks out a tool's submodule (recursively)
	git -C $(TOP) submodule update --init --recursive $(dir.$*)

$(addprefix build.,$(TOOLS)): build.%: ## builds a tool if its submodule or patches changed
	$(if $(deps.$*),@$(MAKE) $(addprefix build.,$(deps.$*)))
	@$(MAKE) $(call stamp,$*)

$(addprefix rebuild.,$(TOOLS)): rebuild.%: ## forces a rebuild of a tool
	@$(MAKE) clean.$*
	@$(MAKE) build.$*

$(addprefix clean.,$(TOOLS)): clean.%: ## removes a tool's work directory and build stamp
	rm -rf $(BP_WORK_DIR)/$* $(BP_STAMP_DIR)/$*.build.*

$(BP_STAMP_DIR)/%:
	$(eval tool := $(firstword $(subst .build., ,$*)))
	$(MAKE) checkout.$(tool)
	rm -rf $(BP_WORK_DIR)/$(tool) $(BP_STAMP_DIR)/$(tool).build.*
	mkdir -p $(BP_WORK_DIR)/$(tool) $(BP_BIN_DIR) $(BP_STAMP_DIR)
	$(MAKE) _build.$(tool)
	touch $@

# Patched source: a scratch clone of the submodule with patches/<dir>/*.patch
# applied by `git am --3way`. When a patch stops applying after a bump, `git am`
# names it; resolve in this clone and regenerate it with `git format-patch`.
src = $(BP_WORK_DIR)/$(1)/src
define patched_src
	git clone -q --shared $(TOP)/$(dir.$(1)) $(call src,$(1))
	git -C $(call src,$(1)) checkout -q --detach $(call sha,$(1))
	$(if $(call patches,$(1)),git -C $(call src,$(1)) \
		-c user.name=black-parrot-tools -c user.email=black-parrot-tools@localhost \
		am -q --3way $(call patches,$(1)))
endef

define cmake_build
	cmake -B $(BP_WORK_DIR)/$(1) -S $(TOP)/$(dir.$(1)) \
		-DCMAKE_INSTALL_PREFIX=$(BP_INSTALL_DIR) \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_EXE_LINKER_FLAGS="$(LINK_STRIP) $(LDFLAGS)" \
		$(2)
	cmake --build $(BP_WORK_DIR)/$(1) -j $(JOBS)
	cmake --install $(BP_WORK_DIR)/$(1)
endef

##########################################################
## Tool recipes
##########################################################

.PHONY: $(addprefix _build.,$(TOOLS))

_build.verilator:
	$(call patched_src,verilator)
	cd $(call src,verilator) && autoconf && LDFLAGS="$(LINK_STRIP) $(LDFLAGS)" \
		./configure --prefix=$(BP_INSTALL_DIR)
	$(MAKE) -C $(call src,verilator) -j $(JOBS)
	$(MAKE) -C $(call src,verilator) install

# Nested deps (e.g. capnproto) still declare cmake_minimum_required < 3.5,
# which CMake 4 rejects
_build.surelog:
	$(call cmake_build,surelog,-DCMAKE_POLICY_VERSION_MINIMUM=3.5)

_build.yosys:
	$(call cmake_build,yosys,)

# Python only; runs the yosys next to it
_build.sby:
	$(call patched_src,sby)
	$(MAKE) -C $(call src,sby) install PREFIX=$(BP_INSTALL_DIR)

# Yosys plugins and a Python driver
_build.eqy:
	$(call patched_src,eqy)
	$(MAKE) -C $(call src,eqy) -j $(JOBS) build YOSYS_CONFIG=$(BP_BIN_DIR)/yosys-config
	$(MAKE) -C $(call src,eqy) install PREFIX=$(BP_INSTALL_DIR) YOSYS_CONFIG=$(BP_BIN_DIR)/yosys-config

# Needs more packages than the other tools (see the README), so only tools_lec
# builds it. It installs shared libraries and headers next to the program, so it
# gets a prefix of its own in lib/kepler-formal.
kepler_dir = $(BP_INSTALL_DIR)/lib/kepler-formal
_build.kepler-formal:
	cmake -B $(BP_WORK_DIR)/kepler-formal -S $(TOP)/kepler-formal \
		-DCMAKE_INSTALL_PREFIX=$(kepler_dir) \
		-DCMAKE_INSTALL_RPATH='$(ORIGIN_RPATH)/../lib' \
		-DCMAKE_BUILD_TYPE=Release \
		-DENABLE_UNIT_TESTS=OFF \
		-DCMAKE_EXE_LINKER_FLAGS="$(LINK_STRIP) $(LDFLAGS)"
	cmake --build $(BP_WORK_DIR)/kepler-formal -j $(JOBS)
	rm -rf $(kepler_dir)
	cmake --install $(BP_WORK_DIR)/kepler-formal
	ln -sf ../lib/kepler-formal/bin/kepler-formal $(BP_BIN_DIR)/kepler-formal

_build.axe:
	$(call patched_src,axe)
	cd $(call src,axe)/src && ./make.sh
	cp $(call src,axe)/src/axe $(BP_BIN_DIR)

# Installs the generator scripts and its Cacti build (without objects) to
# lib/bsg_fakeram; run it with CACTI_BUILD_DIR=<that>/tools/cacti
fakeram_dir = $(BP_INSTALL_DIR)/lib/bsg_fakeram
_build.bsg_fakeram:
	$(call patched_src,bsg_fakeram)
	$(MAKE) -j1 -C $(call src,bsg_fakeram) tools
	rm -rf $(fakeram_dir) && mkdir -p $(fakeram_dir)/tools
	cp -r $(call src,bsg_fakeram)/scripts $(fakeram_dir)/
	cp -r $(call src,bsg_fakeram)/tools/cacti $(fakeram_dir)/tools/
	rm -rf $(fakeram_dir)/tools/cacti/.git $(fakeram_dir)/tools/cacti/obj_*

PYVERILOG_URL := https://github.com/PyHDI/Pyverilog.git
PYVERILOG_VER := 1.1.3
_build.bsg_sv2v:
	$(call patched_src,bsg_sv2v)
	$(eval scripts := $(BP_INSTALL_DIR)/lib/bsg_sv2v/scripts)
	rm -rf $(scripts) && mkdir -p $(scripts)
	cp -r $(call src,bsg_sv2v)/scripts/* $(scripts)
	git clone -q -b $(PYVERILOG_VER) $(PYVERILOG_URL) $(BP_WORK_DIR)/bsg_sv2v/Pyverilog
	git -C $(BP_WORK_DIR)/bsg_sv2v/Pyverilog apply $(call src,bsg_sv2v)/patches/pyverilog_add_wirelist_reglist.patch
	git -C $(BP_WORK_DIR)/bsg_sv2v/Pyverilog apply $(call src,bsg_sv2v)/patches/pyverilog_sensitivity_comp.patch
	cd $(BP_WORK_DIR)/bsg_sv2v/Pyverilog && $(PYTHON) setup.py install --install-lib=$(scripts)/py
	ln -sf ../lib/bsg_sv2v/scripts/bsg_sv2v_run.sh $(BP_BIN_DIR)/bsg_sv2v_run.sh

strip: ## strips installed ELF binaries
	find $(BP_INSTALL_DIR) -type f -exec sh -c 'for f; do \
		file "$$f" | grep -qE "ELF (.* )?(executable|shared)" && strip "$$f" 2>/dev/null; \
	done; true' sh {} +

# CI and maintenance targets: smoke.<tool>, canary, bump.<tool>, versions
include $(TOP)/ci/ci.mk

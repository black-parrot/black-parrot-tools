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

# macOS: dependencies come from docker/Brewfile. Apple's bison, flex and java
# are too old or stubs, and Homebrew keeps these packages off the default
# search paths, so put them first.
HOMEBREW_PREFIX ?= $(shell brew --prefix 2>/dev/null)
ifneq ($(HOMEBREW_PREFIX),)
brew_opt := $(HOMEBREW_PREFIX)/opt
export PATH := $(brew_opt)/bison/bin:$(brew_opt)/flex/bin:$(brew_opt)/openjdk/bin:$(PATH)
export CPATH := $(brew_opt)/flex/include$(if $(CPATH),:$(CPATH))
export CMAKE_PREFIX_PATH := $(subst $(eval) ,:,$(addprefix $(brew_opt)/,readline libffi tcl-tk flex))$(if $(CMAKE_PREFIX_PATH),:$(CMAKE_PREFIX_PATH))
endif
else
LINK_STRIP ?= -s -Wl,--gc-sections
endif

TOOLS := verilator surelog yosys axe bsg_sv2v bsg_fakeram

# submodule directory for each tool
dir.verilator   := verilator
dir.surelog     := Surelog
dir.yosys       := yosys
dir.axe         := axe
dir.bsg_sv2v    := bsg_sv2v
dir.bsg_fakeram := bsg_fakeram

# what bump.<tool> follows: the newest release tag, or the upstream default
# branch for tools that don't tag releases
follow.verilator   := tag
follow.surelog     := tag
follow.yosys       := tag
follow.axe         := head
follow.bsg_sv2v    := head
follow.bsg_fakeram := head

# release tags: v1.2 or v1.2.3 (no -rc, -dev, ...)
RELEASE_TAG := ^v[0-9]+(\.[0-9]+)+$$

# build stamp key: <submodule sha in the index>[-<patch hash>]
sha     = $(shell git -C $(TOP) ls-files -s $(dir.$(1)) | cut -d' ' -f2)
patches = $(sort $(wildcard $(BP_PATCH_DIR)/$(dir.$(1))/*.patch))
key     = $(call sha,$(1))$(if $(call patches,$(1)),-$(shell cat $(call patches,$(1)) | $(SHA1) | cut -c1-12))
stamp   = $(BP_STAMP_DIR)/$(1).build.$(call key,$(1))

##########################################################
## Top-level targets
##########################################################

.PHONY: help tools_lite tools tools_bsg checkout versions clean

help: ## lists targets
	@grep -hE '^[^#[:space:]].*:.*## ' $(MAKEFILE_LIST) \
		| sed -E 's/^\$$\(addprefix ([a-z]+)\.,\$$\(TOOLS\)\): [a-z]+\.%/\1.<tool>/' \
		| awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

tools_lite: ## builds the minimal simulation tools (verilator)
tools_lite: build.verilator
	@$(MAKE) strip

tools: ## builds the standard tools
tools: tools_lite build.surelog build.yosys build.axe
	@$(MAKE) strip

tools_bsg: ## builds the standard tools plus BSG tools (bsg_sv2v, bsg_fakeram)
tools_bsg: tools build.bsg_sv2v build.bsg_fakeram
	@$(MAKE) strip

checkout: ## checks out every tool submodule
checkout: $(addprefix checkout.,$(TOOLS))

versions: ## prints the version (tag or commit) each tool is pinned to
	@$(foreach t,$(TOOLS),printf '%-12s %s\n' $(t) \
		"$$(git -C $(TOP)/$(dir.$(t)) describe --tags --always $(call sha,$(t)) 2>/dev/null || echo $(call sha,$(t)))";)

clean: ## removes the work and install directories
	rm -rf $(BP_WORK_DIR) $(BP_INSTALL_DIR)

##########################################################
## Per-tool targets: checkout.<tool>, build.<tool>, rebuild.<tool>, clean.<tool>, bump.<tool>
##########################################################

.PHONY: $(foreach t,$(TOOLS),checkout.$(t) build.$(t) rebuild.$(t) clean.$(t) bump.$(t)) strip

$(addprefix checkout.,$(TOOLS)): checkout.%: ## checks out a tool's submodule (recursively)
	git -C $(TOP) submodule update --init --recursive $(dir.$*)

$(addprefix build.,$(TOOLS)): build.%: ## builds a tool if its submodule or patches changed
	@$(MAKE) $(call stamp,$*)

$(addprefix rebuild.,$(TOOLS)): rebuild.%: ## forces a rebuild of a tool
	@$(MAKE) clean.$*
	@$(MAKE) build.$*

$(addprefix clean.,$(TOOLS)): clean.%: ## removes a tool's work directory and build stamp
	rm -rf $(BP_WORK_DIR)/$* $(BP_STAMP_DIR)/$*.build.*

# Stages the new submodule commit; never moves a submodule backwards or onto a
# release that doesn't contain the current commit
$(addprefix bump.,$(TOOLS)): bump.%: ## moves a tool's submodule to its newest release (or upstream head)
	@git -C $(TOP) submodule update --init $(dir.$*)
	@cd $(TOP)/$(dir.$*) && cur=$$(git rev-parse HEAD) && \
	if [ "$(follow.$*)" = tag ]; then \
		new=$$(git ls-remote --tags --refs origin | sed 's|.*refs/tags/||' \
			| grep -E '$(RELEASE_TAG)' | sort -V | tail -n1); \
		[ -n "$$new" ] || { echo "$*: no release tags found"; exit 1; }; \
		git fetch -q origin tag "$$new"; \
	else \
		new=FETCH_HEAD; \
		git fetch -q origin HEAD; \
	fi && \
	if git merge-base --is-ancestor "$$new" "$$cur"; then \
		echo "$*: up to date ($$(git describe --tags --always "$$cur"))"; \
	elif ! git merge-base --is-ancestor "$$cur" "$$new"; then \
		echo "$*: $$new does not contain the current commit; not moving"; \
	else \
		git checkout -q --detach "$$new" && git -C $(TOP) add $(dir.$*) && \
		echo "$*: $$(git describe --tags --always "$$cur") -> $$(git describe --tags --always HEAD)"; \
	fi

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
	cd $(TOP)/verilator && autoconf
	cd $(BP_WORK_DIR)/verilator && LDFLAGS="$(LINK_STRIP) $(LDFLAGS)" \
		$(TOP)/verilator/configure --srcdir=$(TOP)/verilator --prefix=$(BP_INSTALL_DIR)
	$(MAKE) -C $(BP_WORK_DIR)/verilator -j $(JOBS)
	$(MAKE) -C $(BP_WORK_DIR)/verilator install

# Nested deps (e.g. capnproto) still declare cmake_minimum_required < 3.5,
# which CMake 4 rejects
_build.surelog:
	$(call cmake_build,surelog,-DCMAKE_POLICY_VERSION_MINIMUM=3.5)

_build.yosys:
	$(call cmake_build,yosys,)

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

##########################################################
## Smoke tests: run each tool on the small inputs in test/. CI runs each one
## right after building the tool.
##########################################################

SMOKE_DIR := $(BP_WORK_DIR)/smoke
TEST_DIR  := $(TOP)/test

.PHONY: smoke $(addprefix smoke.,$(TOOLS))

smoke: ## runs all smoke tests
smoke: $(addprefix smoke.,$(TOOLS))

$(addprefix smoke.,$(TOOLS)): smoke.%: ## runs a tool on the inputs in test/
	rm -rf $(SMOKE_DIR)/$*
	mkdir -p $(SMOKE_DIR)/$*
	$(MAKE) _smoke.$*

.PHONY: $(addprefix _smoke.,$(TOOLS))

# Build and run a self-checking bench
_smoke.verilator:
	$(BP_BIN_DIR)/verilator --binary -j $(JOBS) --top-module smoke_tb \
		-Mdir $(SMOKE_DIR)/verilator/obj $(TEST_DIR)/smoke.sv
	$(SMOKE_DIR)/verilator/obj/Vsmoke_tb | tee $(SMOKE_DIR)/verilator/sim.log
	grep -q '^PASS' $(SMOKE_DIR)/verilator/sim.log

# Elaborate to UHDM and check that the design made it into the database
_smoke.surelog:
	$(BP_BIN_DIR)/surelog -parse -elabuhdm -top smoke_top $(TEST_DIR)/smoke.sv \
		-o $(SMOKE_DIR)/surelog
	$(BP_BIN_DIR)/uhdm-dump $(SMOKE_DIR)/surelog/slpp_all/surelog.uhdm > $(SMOKE_DIR)/surelog/dump.txt
	grep -q smoke_counter $(SMOKE_DIR)/surelog/dump.txt

# Synthesize through the built-in slang frontend and check for the flops
yosys_smoke := read_slang $(TEST_DIR)/smoke.sv --top smoke_top; synth -top smoke_top; select -assert-min 8 t:$$_*DFF*
_smoke.yosys:
	$(BP_BIN_DIR)/yosys -q -p '$(yosys_smoke)'

# The trace is forbidden under SC and allowed under TSO
_smoke.axe:
	test "$$($(BP_BIN_DIR)/axe check SC $(TEST_DIR)/smoke.axe)" = NO
	test "$$($(BP_BIN_DIR)/axe check TSO $(TEST_DIR)/smoke.axe)" = OK

# The DC elaboration step needs a license; check the Python stage after it
_smoke.bsg_sv2v:
	test -x $(BP_BIN_DIR)/bsg_sv2v_run.sh
	cd $(SMOKE_DIR)/bsg_sv2v && $(PYTHON) $(BP_INSTALL_DIR)/lib/bsg_sv2v/scripts/py/bsg_elab_to_rtl.py \
		-i $(TEST_DIR)/smoke_elab.v -o smoke_elab.sv2v.v
	! grep -q GTECH_ $(SMOKE_DIR)/bsg_sv2v/smoke_elab.sv2v.v
	grep -q 'assign n1 = a & b;' $(SMOKE_DIR)/bsg_sv2v/smoke_elab.sv2v.v

# Generate one SRAM with the installed generator
_smoke.bsg_fakeram:
	CACTI_BUILD_DIR=$(fakeram_dir)/tools/cacti $(PYTHON) $(fakeram_dir)/scripts/run.py \
		$(TEST_DIR)/smoke_fakeram.cfg --output_dir $(SMOKE_DIR)/bsg_fakeram
	cd $(SMOKE_DIR)/bsg_fakeram/smoke_sram_32x32_1rw && test -s smoke_sram_32x32_1rw.lib \
		&& test -s smoke_sram_32x32_1rw.lef && test -s smoke_sram_32x32_1rw.v

##########################################################
## Canary: build BlackParrot with the installed tools and run its demo program.
## CI runs this against the packaged tools. BP_REF picks the BlackParrot ref.
##########################################################

BP_URL ?= https://github.com/black-parrot/black-parrot.git
BP_REF ?= master
CANARY_DIR := $(BP_WORK_DIR)/canary

# BlackParrot uses the same BP_* variable names; don't leak ours into it
canary_make = env -u MAKEFLAGS -u MAKELEVEL -u BP_DIR -u BP_WORK_DIR -u BP_INSTALL_DIR \
	BP_TOOLS_INSTALL_DIR=$(BP_INSTALL_DIR) make

.PHONY: canary
canary: ## builds BlackParrot (BP_REF) with the installed tools and runs its demo program
	rm -rf $(CANARY_DIR)
	git clone -q --depth 1 --branch $(BP_REF) $(BP_URL) $(CANARY_DIR)
	$(canary_make) -C $(CANARY_DIR) checkout
	$(canary_make) -C $(CANARY_DIR) libs_lite
	$(canary_make) -C $(CANARY_DIR)/bp_top/verilator build.verilator sim.verilator

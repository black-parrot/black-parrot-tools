## black-parrot-tools: builds the open-source tools BlackParrot uses.
##
## Each tool is a submodule. A tool's build is stamped with its submodule SHA
## and a hash of its patches (patches/<tool>/*.patch), so bumping a submodule
## or editing a patch rebuilds it. Patched tools build from a scratch clone in
## $(BP_WORK_DIR)/<tool>/src, so submodule checkouts are never modified.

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
JOBS   ?= $(shell nproc 2>/dev/null || echo 4)

# Linker flags for release builds
LINK_STRIP ?= -s -Wl,--gc-sections

TOOLS := verilator surelog yosys axe bsg_sv2v bsg_fakeram

# submodule directory for each tool
dir.verilator   := verilator
dir.surelog     := Surelog
dir.yosys       := yosys
dir.axe         := axe
dir.bsg_sv2v    := bsg_sv2v
dir.bsg_fakeram := bsg_fakeram

# build stamp key: <submodule sha in the index>[-<patch hash>]
sha     = $(shell git -C $(TOP) ls-files -s $(dir.$(1)) | cut -d' ' -f2)
patches = $(sort $(wildcard $(BP_PATCH_DIR)/$(dir.$(1))/*.patch))
key     = $(call sha,$(1))$(if $(call patches,$(1)),-$(shell cat $(call patches,$(1)) | sha1sum | cut -c1-12))
stamp   = $(BP_STAMP_DIR)/$(1).build.$(call key,$(1))

##########################################################
## Top-level targets
##########################################################

.PHONY: help tools_lite tools tools_bsg checkout clean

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

clean: ## removes the work and install directories
	rm -rf $(BP_WORK_DIR) $(BP_INSTALL_DIR)

##########################################################
## Per-tool targets: checkout.<tool>, build.<tool>, rebuild.<tool>, clean.<tool>
##########################################################

.PHONY: $(foreach t,$(TOOLS),checkout.$(t) build.$(t) rebuild.$(t) clean.$(t)) strip

$(addprefix checkout.,$(TOOLS)): checkout.%: ## checks out a tool's submodule (recursively)
	git -C $(TOP) submodule update --init --recursive $(dir.$*)

$(addprefix build.,$(TOOLS)): build.%: ## builds a tool if its submodule or patches changed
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

# Builds in place; consumers use the Cacti build under bsg_fakeram/tools
_build.bsg_fakeram:
	$(MAKE) -C $(TOP)/bsg_fakeram clean_tools
	$(MAKE) -j1 -C $(TOP)/bsg_fakeram tools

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
	ln -sfr $(scripts)/bsg_sv2v_run.sh $(BP_BIN_DIR)/bsg_sv2v_run.sh

strip: ## strips installed ELF binaries
	find $(BP_INSTALL_DIR) -type f -exec sh -c 'for f; do \
		file "$$f" | grep -qE "ELF (.* )?(executable|shared)" && strip "$$f" 2>/dev/null; \
	done; true' sh {} +

##########################################################
## Smoke tests: check that each installed tool runs. CI runs these same targets.
##########################################################

SMOKE_TOOLS := verilator surelog yosys axe

.PHONY: smoke $(addprefix smoke.,$(SMOKE_TOOLS))

smoke: ## runs all smoke tests
smoke: $(addprefix smoke.,$(SMOKE_TOOLS))

smoke.verilator: ## checks that verilator runs
	$(BP_BIN_DIR)/verilator --version

smoke.surelog: ## checks that surelog and uhdm-dump run
	$(BP_BIN_DIR)/surelog --version
	$(BP_BIN_DIR)/uhdm-dump --version

smoke.yosys: ## checks that yosys runs with its built-in slang frontend
	$(BP_BIN_DIR)/yosys --version
	$(BP_BIN_DIR)/yosys -q -p 'help read_slang' > /dev/null

smoke.axe: ## checks that axe is installed
	test -x $(BP_BIN_DIR)/axe

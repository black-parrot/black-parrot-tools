## CI and maintenance targets, included by the top-level Makefile (run them from
## the repo root): smoke tests, the BlackParrot canary, and the tool bump and
## version targets the GitHub workflows use.

##########################################################
## Versions and bumps
##########################################################

# what bump.<tool> follows: the newest release tag, or the upstream default
# branch for tools that don't tag releases
follow.verilator   := tag
follow.surelog     := tag
follow.yosys       := tag
follow.axe         := head
follow.bsg_sv2v    := head
follow.bsg_fakeram := head
follow.sby           := tag
follow.eqy           := tag
follow.kepler-formal := head

# release tags: v1.2 or v1.2.3 (no -rc, -dev, ...)
RELEASE_TAG := ^v[0-9]+(\.[0-9]+)+$$

.PHONY: versions $(addprefix bump.,$(TOOLS))

versions: ## prints the version (tag or commit) each tool is pinned to
	@$(foreach t,$(TOOLS),printf '%-12s %s\n' $(t) \
		"$$(git -C $(TOP)/$(dir.$(t)) describe --tags --always $(call sha,$(t)) 2>/dev/null || echo $(call sha,$(t)))";)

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

##########################################################
## Smoke tests: run each tool on the small inputs in ci/. CI runs each one
## right after building the tool.
##########################################################

SMOKE_DIR := $(BP_WORK_DIR)/smoke
CI_DIR    := $(TOP)/ci

.PHONY: smoke $(addprefix smoke.,$(TOOLS))

smoke: ## runs all smoke tests
smoke: $(addprefix smoke.,$(TOOLS))

$(addprefix smoke.,$(TOOLS)): smoke.%: ## runs a tool on the inputs in ci/
	rm -rf $(SMOKE_DIR)/$*
	mkdir -p $(SMOKE_DIR)/$*
	$(MAKE) _smoke.$*

.PHONY: $(addprefix _smoke.,$(TOOLS))

# Build and run a self-checking bench, with FST tracing compiled in (its
# writer needs the lz4 headers at model build time)
_smoke.verilator:
	$(BP_BIN_DIR)/verilator --binary --trace-fst -j $(JOBS) --top-module smoke_tb \
		-Mdir $(SMOKE_DIR)/verilator/obj $(CI_DIR)/smoke.sv
	$(SMOKE_DIR)/verilator/obj/Vsmoke_tb | tee $(SMOKE_DIR)/verilator/sim.log
	grep -q '^PASS' $(SMOKE_DIR)/verilator/sim.log

# Elaborate to UHDM and check that the design made it into the database
_smoke.surelog:
	$(BP_BIN_DIR)/surelog -parse -elabuhdm -top smoke_top $(CI_DIR)/smoke.sv \
		-o $(SMOKE_DIR)/surelog
	$(BP_BIN_DIR)/uhdm-dump $(SMOKE_DIR)/surelog/slpp_all/surelog.uhdm > $(SMOKE_DIR)/surelog/dump.txt
	grep -q smoke_counter $(SMOKE_DIR)/surelog/dump.txt

# Synthesize through the built-in slang frontend and check for the flops
yosys_smoke := read_slang $(CI_DIR)/smoke.sv --top smoke_top; synth -top smoke_top; select -assert-min 8 t:$$_*DFF*
_smoke.yosys:
	$(BP_BIN_DIR)/yosys -q -p '$(yosys_smoke)'

# The trace is forbidden under SC and allowed under TSO
_smoke.axe:
	test "$$($(BP_BIN_DIR)/axe check SC $(CI_DIR)/smoke.axe)" = NO
	test "$$($(BP_BIN_DIR)/axe check TSO $(CI_DIR)/smoke.axe)" = OK

# The DC elaboration step needs a license; check the Python stage after it
_smoke.bsg_sv2v:
	test -x $(BP_BIN_DIR)/bsg_sv2v_run.sh
	cd $(SMOKE_DIR)/bsg_sv2v && $(PYTHON) $(BP_INSTALL_DIR)/lib/bsg_sv2v/scripts/py/bsg_elab_to_rtl.py \
		-i $(CI_DIR)/smoke_elab.v -o smoke_elab.sv2v.v
	! grep -q GTECH_ $(SMOKE_DIR)/bsg_sv2v/smoke_elab.sv2v.v
	grep -q 'assign n1 = a & b;' $(SMOKE_DIR)/bsg_sv2v/smoke_elab.sv2v.v

# Generate one SRAM with the installed generator
_smoke.bsg_fakeram:
	CACTI_BUILD_DIR=$(fakeram_dir)/tools/cacti $(PYTHON) $(fakeram_dir)/scripts/run.py \
		$(CI_DIR)/smoke_fakeram.cfg --output_dir $(SMOKE_DIR)/bsg_fakeram
	cd $(SMOKE_DIR)/bsg_fakeram/smoke_sram_32x32_1rw && test -s smoke_sram_32x32_1rw.lib \
		&& test -s smoke_sram_32x32_1rw.lef && test -s smoke_sram_32x32_1rw.v

# Three versions of one counter (smoke_lec.sv): the refactored one has to be
# proven the same as the original, and the broken one has to be told apart. A
# checker that passes everything fails here.
lec_inputs := $(addprefix $(CI_DIR)/,smoke_lec.sv smoke.sby smoke_refactored.eqy smoke_broken.eqy)
lec_path   := PATH="$(BP_BIN_DIR):$$PATH"

# smoke.sby states which result each task expects
_smoke.sby:
	cp $(lec_inputs) $(SMOKE_DIR)/sby
	cd $(SMOKE_DIR)/sby && $(lec_path) sby -f smoke.sby
	grep -q PASS $(SMOKE_DIR)/sby/smoke_refactored/status
	grep -q FAIL $(SMOKE_DIR)/sby/smoke_broken/status

# EQY exits with 2 when a partition isn't equivalent
_smoke.eqy:
	cp $(lec_inputs) $(SMOKE_DIR)/eqy
	cd $(SMOKE_DIR)/eqy && $(lec_path) eqy -f smoke_refactored.eqy
	cd $(SMOKE_DIR)/eqy && rc=0 && { $(lec_path) eqy -f smoke_broken.eqy || rc=$$?; } && test $$rc = 2

# Kepler-Formal exits with 3 when it has a counterexample
kepler_smoke = $(BP_BIN_DIR)/kepler-formal -sv -v sec --sec-reset-cycles 1 --sec-reset-port reset_i=1 \
	--sv_design1_flist original.f --sv_design1_top smoke_lec --sv_design2_flist $(1).f --sv_design2_top smoke_lec
_smoke.kepler-formal:
	cp $(lec_inputs) $(SMOKE_DIR)/kepler-formal
	cd $(SMOKE_DIR)/kepler-formal && echo smoke_lec.sv > original.f \
		&& echo '-DREFACTORED smoke_lec.sv' > refactored.f && echo '-DBROKEN smoke_lec.sv' > broken.f
	cd $(SMOKE_DIR)/kepler-formal && $(call kepler_smoke,refactored)
	cd $(SMOKE_DIR)/kepler-formal && rc=0 && { $(call kepler_smoke,broken) || rc=$$?; } && test $$rc = 3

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

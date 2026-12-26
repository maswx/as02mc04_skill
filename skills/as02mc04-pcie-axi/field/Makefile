SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c
SRC := $(abspath .)
OUT ?= $(SRC)/../build/field
VIVADO ?= vivado
VCS ?= vcs
RUN = $(VIVADO) -mode batch -nojournal
RTL ?= $(SRC)/examples
NAME ?= sub
TB ?= $(SRC)/sim/tb.sv
KIT ?=
BASE_FILES := locked.dcp add/routed.dcp add/masw_tandem1.bit add/masw_tandem2.bit add/stage1.mcs
DEFINE ?= $(if $(filter $(SRC)/examples,$(abspath $(RTL))),$(if $(filter mux,$(NAME)),MUX,SUB),)

.PHONY: base module sim import-base sim-user verify-module
# A new base changes the identity of both stages. Never replace a deployed base.
base:
	test ! -e "$(OUT)" && mkdir -p "$(OUT)"
	cd "$(OUT)" && $(RUN) -log ip.log -source "$(SRC)/tcl/ip.tcl"
	cd "$(OUT)" && $(RUN) -log floorplan.log -source "$(SRC)/tcl/example.tcl"
	cd "$(OUT)" && $(RUN) -log static.log -source "$(SRC)/tcl/static.tcl"
	cd "$(OUT)" && mkdir add && cd add && $(RUN) -log user.log -source "$(SRC)/tcl/user.tcl" -tclargs "$(SRC)/examples" user.dcp ADD
	cd "$(OUT)" && $(RUN) -log add/impl.log -source "$(SRC)/tcl/implement.tcl" -tclargs add
	cd "$(OUT)" && sha256sum $(BASE_FILES) >base.sha256 && sha256sum base.sha256 add/masw_tandem2.bit add/update.bit >add/module.sha256

module:
	[[ "$(NAME)" =~ ^[A-Za-z][A-Za-z0-9_]*$$ && "$(NAME)" != add ]]
	cd "$(OUT)" && sha256sum $(BASE_FILES) | cmp - base.sha256 && mkdir "$(NAME)"
	cd "$(OUT)/$(NAME)" && $(RUN) -log user.log -source "$(SRC)/tcl/user.tcl" -tclargs "$(abspath $(RTL))" user.dcp "$(DEFINE)"
	cd "$(OUT)" && $(RUN) -log "$(NAME)/impl.log" -source "$(SRC)/tcl/implement.tcl" -tclargs "$(NAME)"
	cd "$(OUT)" && grep -q '^PR_VERIFY_PASS' "$(NAME)/impl.log" && sha256sum base.sha256 "$(NAME)/masw_tandem2.bit" "$(NAME)/update.bit" >"$(NAME)/module.sha256"

sim:
	set -e; for variant in ADD SUB MUX; do \
	    dir="$(OUT)/sim_$$variant"; mkdir -p "$$dir"; cd "$$dir"; \
	    $(VCS) -full64 -sverilog -debug_access+all +incdir+"$(SRC)/rtl" +define+$$variant "$(SRC)/examples/user_top.sv" "$(SRC)/sim/tb.sv" -top tb -o simv -l compile.log; \
	    ./simv -no_save -l sim.log; grep -q '^PASS AXI-Lite' sim.log; \
	done

# Copy only the files used by module, never build in the deployment kit.
import-base:
	test -n "$(KIT)" && test -f "$(KIT)/base.sha256" && test ! -e "$(OUT)"
	cd "$(KIT)" && sha256sum $(BASE_FILES) | cmp - base.sha256
	mkdir -p "$(dir $(OUT))" && mkdir "$(OUT)" && mkdir "$(OUT)/add"
	cd "$(KIT)" && cp --parents base.sha256 $(BASE_FILES) "$(abspath $(OUT))/"
	cd "$(OUT)" && sha256sum -c base.sha256

# Explicitly run the user's RTL and testbench. Keep the testbench outside RTL.
sim-user:
	[[ "$(NAME)" =~ ^[A-Za-z][A-Za-z0-9_]*$$ ]]
	set -eo pipefail; shopt -s nullglob; \
	    files=("$(abspath $(RTL))"/*.sv "$(abspath $(RTL))"/*.v); \
	    (( $${#files[@]} > 0 )) && test -s "$(abspath $(TB))" || { echo "Check RTL and TB"; exit 1; }; \
	    mapfile -t files < <(printf '%s\n' "$${files[@]}" | LC_ALL=C sort); \
	    dir="$(OUT)/sim_$(NAME)"; mkdir -p "$$dir"; cd "$$dir"; \
	    $(VCS) -full64 -sverilog +incdir+"$(SRC)/rtl" +incdir+"$(abspath $(RTL))" $(if $(DEFINE),+define+$(DEFINE)) \
	        "$${files[@]}" "$(abspath $(TB))" -top tb -o simv -l compile.log; \
	    ./simv -no_save -l sim.log; grep -q '^PASS ' sim.log

# Check exact contents as well as hashes, so a truncated manifest cannot pass.
verify-module:
	[[ "$(NAME)" =~ ^[A-Za-z][A-Za-z0-9_]*$$ ]]
	cd "$(OUT)" && sha256sum $(BASE_FILES) | cmp - base.sha256
	cd "$(OUT)" && sha256sum base.sha256 "$(NAME)/masw_tandem2.bit" "$(NAME)/update.bit" | cmp - "$(NAME)/module.sha256"
	cd "$(OUT)" && sha256sum base.sha256 "$(NAME)/masw_tandem2.bit"

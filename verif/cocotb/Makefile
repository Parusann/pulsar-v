# Run the full cocotb suite: make -C verif/cocotb
SUBDIRS = alu decoder hazard btb core_sc core_pipe

.PHONY: all $(SUBDIRS) regfile

all: $(SUBDIRS) regfile

$(SUBDIRS):
	$(MAKE) -C $@

# The register file runs twice: without write-through bypass (single-cycle
# core configuration) and with it (pipelined core configuration).
regfile:
	$(MAKE) -C regfile BYPASS=0 SIM_BUILD=sim_build_b0
	$(MAKE) -C regfile BYPASS=1 SIM_BUILD=sim_build_b1

include ../common.mk

VERILOG_SOURCES = $(REPO)/rtl/pulsar_hazard.sv
COCOTB_TOPLEVEL = pulsar_hazard
COCOTB_TEST_MODULES = test_hazard

include $(shell cocotb-config --makefiles)/Makefile.sim

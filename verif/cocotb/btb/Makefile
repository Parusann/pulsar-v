include ../common.mk

VERILOG_SOURCES = $(REPO)/rtl/pulsar_btb.sv
COCOTB_TOPLEVEL = pulsar_btb
COCOTB_TEST_MODULES = test_btb

include $(shell cocotb-config --makefiles)/Makefile.sim

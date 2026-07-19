include ../common.mk

BYPASS ?= 0
export BYPASS
COMPILE_ARGS += -Ppulsar_regfile.WriteBypass=$(BYPASS)

VERILOG_SOURCES = $(REPO)/rtl/pulsar_regfile.sv
COCOTB_TOPLEVEL = pulsar_regfile
COCOTB_TEST_MODULES = test_regfile

include $(shell cocotb-config --makefiles)/Makefile.sim

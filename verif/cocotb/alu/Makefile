include ../common.mk

VERILOG_SOURCES = $(REPO)/rtl/pulsar_alu.sv
COCOTB_TOPLEVEL = pulsar_alu
COCOTB_TEST_MODULES = test_alu

include $(shell cocotb-config --makefiles)/Makefile.sim

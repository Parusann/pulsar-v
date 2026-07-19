include ../common.mk

VERILOG_SOURCES = $(REPO)/rtl/pulsar_decoder.sv
COCOTB_TOPLEVEL = pulsar_decoder
COCOTB_TEST_MODULES = test_decoder

include $(shell cocotb-config --makefiles)/Makefile.sim

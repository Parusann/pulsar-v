include ../common.mk

VERILOG_SOURCES = \
    $(REPO)/rtl/pulsar_alu.sv \
    $(REPO)/rtl/pulsar_regfile.sv \
    $(REPO)/rtl/pulsar_decoder.sv \
    $(REPO)/rtl/pulsar_csr.sv \
    $(REPO)/rtl/pulsar_sc_core.sv \
    $(REPO)/verif/tb/pulsar_mem_model.sv \
    $(REPO)/verif/tb/tb_sc_cocotb.sv
COCOTB_TOPLEVEL = tb_sc_cocotb
COCOTB_TEST_MODULES = test_core_sc

include $(shell cocotb-config --makefiles)/Makefile.sim

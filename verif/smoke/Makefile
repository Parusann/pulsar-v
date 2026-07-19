# cocotb loads a Python VPI library into the simulator, so the simulator must
# be glibc-compatible with the system Python: use the distro Icarus build, not
# the oss-cad-suite one.
export PATH := /usr/bin:$(PATH)

SIM ?= icarus
TOPLEVEL_LANG ?= verilog
VERILOG_SOURCES = $(PWD)/blinker.sv
COCOTB_TOPLEVEL = blinker
COCOTB_TEST_MODULES = test_blinker

include $(shell cocotb-config --makefiles)/Makefile.sim

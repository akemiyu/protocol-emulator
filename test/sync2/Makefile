# defaults
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../../src
PROJECT_SOURCES = sync2.sv

# RTL simulation:
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

# Include the testbench sources:
VERILOG_SOURCES += tb_sync2.sv
TOPLEVEL = tb_sync2

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test_sync2

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim
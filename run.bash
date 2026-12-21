#!/bin/bash
set -e  # Exit immediately if any command fails

# 1. Analyze (Compile) design and testbench using VHDL-2008
ghdl -a --std=08 fir_pkg.vhd
ghdl -a --std=08 design.vhd
ghdl -a --std=08 testbench.vhd

# 2. Elaborate the top-level testbench entity
ghdl -e --std=08 tb_fir12

# 3. Run the simulation and dump waveforms to VCD for EPWave
ghdl -r --std=08 tb_fir12 --vcd=dump.vcd

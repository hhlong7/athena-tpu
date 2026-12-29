# Microchip Technology Inc.
# Date: 2026-Dec-28 17:15:27
# This file was generated based on the following SDC source files:
#   C:/fpga/build/dma_58MHz/component/work/icicle_pll/icicle_pll_0/icicle_pll_icicle_pll_0_PF_CCC.sdc
# *** Any modifications to this file will be lost if derived constraints is re-run. ***
#

create_clock -name {REF_CLK_50MHz} -period 20 [ get_ports { REF_CLK_50MHz } ]
create_generated_clock -name {PLL/icicle_pll_0/pll_inst_0/OUT0} -multiply_by 29 -divide_by 25 -source [ get_pins { PLL/icicle_pll_0/pll_inst_0/REF_CLK_0 } ] -phase 0 [ get_pins { PLL/icicle_pll_0/pll_inst_0/OUT0 } ]

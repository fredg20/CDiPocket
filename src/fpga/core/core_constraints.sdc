#
# user core constraints
#
# put your clock groups in here as well as any net assignments
#

set_clock_groups -asynchronous \
 -group [get_clocks bridge_spiclk] \
 -group [get_clocks clk_74a] \
 -group [get_clocks clk_74b] \
 -group [get_clocks {*cdi_pll*|general[0].gpll~PLL_OUTPUT_COUNTER|divclk *cdi_pll*|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}] \
 -group [get_clocks {*cdi_pll*|general[2].gpll~PLL_OUTPUT_COUNTER|divclk}] \
 -group [get_clocks {*dvc_pll*|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]

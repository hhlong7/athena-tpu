// The one clock setting of the board build, in whole MHz.
//
// build_board.tcl reads this line for the PLL, and icicle_top uses it for the
// serial port. Timing constraints follow from the PLL. Change it here only, then
// build again.
package icicle_clock_pkg;
    localparam int CLK_MHZ = 58;
endpackage

`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// icicle_top as a board: its serial port is a virtual serial port of this
// computer (tb/uart_pty.cpp), so the real scripts/icicle_run.py loads and runs
// programs on it. tb/test_icicle.py does that. The port's name is printed first.
// The serial port runs at 8 clocks per bit to keep the simulation short.
// Runs until it is killed, or for +MAX_CYCLES=n.
//////////////////////////////////////////////////////////////////////////////////
import "DPI-C" function int uart_pty_open();
import "DPI-C" function int uart_pty_get();         // a byte, or -1
import "DPI-C" function void uart_pty_put(input int b);

module tb_icicle;
    localparam int BIT = 8;
    localparam int CLK_HZ = icicle_clock_pkg::CLK_MHZ * 1_000_000;

    logic osc = 0;
    always #10 osc = ~osc;

    logic to_board = 1, from_board;
    logic LED0, LED1, LED2, LED3;
    icicle_top #(.BAUD(CLK_HZ / BIT), .LOAD_TIMEOUT(200_000)) board (
        .REF_CLK_50MHz(osc), .UART_RXD(to_board), .UART_TXD(from_board), .*);

    // Computer to board
    int tx_wait = 0, tx_left = 0, tx_byte;
    logic [9:0] tx_bits;
    always @(posedge osc) begin
        if (tx_wait != 0) tx_wait <= tx_wait - 1;
        else if (tx_left != 0) begin
            to_board <= tx_bits[0];
            tx_bits <= tx_bits >> 1;
            tx_left <= tx_left - 1;
            tx_wait <= BIT - 1;
        end else begin
            tx_byte = uart_pty_get();
            if (tx_byte >= 0) begin
                tx_bits <= {1'b1, tx_byte[7:0], 1'b0};
                tx_left <= 10;
            end else tx_wait <= 50;
        end
    end

    // Board to computer
    int rx_wait = 0, rx_n = 0;
    logic [7:0] rx_bits;
    always @(posedge osc) begin
        if (rx_n == 0) begin
            if (cycle > 200 && !from_board) begin rx_n <= 1; rx_wait <= BIT + BIT / 2 - 1; end
        end else if (rx_wait != 0) rx_wait <= rx_wait - 1;
        else begin
            rx_wait <= BIT - 1;
            rx_n <= rx_n + 1;
            if (rx_n <= 8) rx_bits <= {from_board, rx_bits[7:1]};
            else begin
                if (!from_board) begin $display("TB FAIL bad stop bit at cycle %0d", cycle); $fflush; end
                uart_pty_put({24'b0, rx_bits});
                rx_n <= 0;
            end
        end
    end

    logic [2:0] leds = 0;
    logic held = 1;
    longint cycle = 0, max_cycles = 200_000_000;
    initial begin
        void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
        if (uart_pty_open() != 0) $finish;
    end
    always @(posedge osc) begin
        cycle <= cycle + 1;
        leds <= {LED3, LED2, LED1};
        if (cycle > 200 && leds != {LED3, LED2, LED1}) begin
            $display("LEDS run=%b pass=%b fail=%b cycle %0d", LED1, LED2, LED3, cycle);
            $fflush;            // the test reads this while the simulation runs
        end
        // For the test that stops a program in the middle of an engine job.
        held <= board.hold;
        if (board.hold && !held && cycle > 200) begin
            $display("HELD engine busy=%b state=%s memory busy=%b", board.SOC.dma_busy, board.SOC.DMA.state.name(), !board.SOC.s_idle);
            $fflush;
        end
        if (cycle > max_cycles) begin $display("TB FAIL timeout"); $finish; end
    end
endmodule

// ---- models of what Libero supplies: the PLL locks late, the device is ready later
module CLKINT (input logic A, output logic Y);
    assign Y = A;
endmodule
module icicle_pll (input logic REF_CLK_0, output logic OUT0_FABCLK_0, output logic PLL_LOCK_0);
    int n = 0;
    assign OUT0_FABCLK_0 = REF_CLK_0;       // the simulated clock has no real frequency
    assign PLL_LOCK_0 = (n > 40);
    always @(posedge REF_CLK_0) if (n < 100) n <= n + 1;
endmodule
module icicle_init (output logic DEVICE_INIT_DONE);
    initial begin DEVICE_INIT_DONE = 0; #1500 DEVICE_INIT_DONE = 1; end
endmodule

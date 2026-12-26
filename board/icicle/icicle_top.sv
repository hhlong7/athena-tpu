`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: icicle_top
// Description:
//   The complete system on the FPGA of the PolarFire SoC Icicle Kit: Athena,
//   chilliTPU, 256 KB of on-chip memory in place of DDR, and the serial loader.
//   The kit's hardened processors (the MSS) are not used.
//
//   REF_CLK_50MHz -> PLL -> clk, at icicle_clock_pkg::CLK_MHZ
//   UART          the first serial port of the USB connector J11, 115200 8N1
//   LED0          blinks while the clock runs    LED1  a program is running
//   LED2          the program passed             LED3  it failed, or a bus error
//
//   icicle_pll and icicle_init are made by build_board.tcl; CLKINT is a
//   PolarFire macro. tb/tb_icicle.sv has models of all three.
//   PolarFire flip-flops start unknown, so everything here comes from rst.
//////////////////////////////////////////////////////////////////////////////////
module icicle_top #(
    parameter int BAUD = 115_200,
    // An unfinished loader command is dropped after a quarter of a second.
    parameter int LOAD_TIMEOUT = icicle_clock_pkg::CLK_MHZ * 250_000
) (
    input  logic REF_CLK_50MHz,
    input  logic UART_RXD,              // from the computer
    output logic UART_TXD,              // to the computer
    output logic LED0,
    output logic LED1,
    output logic LED2,
    output logic LED3
);
    localparam int CLK_HZ = icicle_clock_pkg::CLK_MHZ * 1_000_000;

    // ---- clock and reset ------------------------------------------------------
    logic ref_clk, clk, pll_lock, init_done;

    CLKINT REF_BUFFER (.A(REF_CLK_50MHz), .Y(ref_clk));
    icicle_pll PLL (.REF_CLK_0(ref_clk), .OUT0_FABCLK_0(clk), .PLL_LOCK_0(pll_lock));
    icicle_init INIT (.DEVICE_INIT_DONE(init_done));

    // Asserted at once, released 16 clocks after the PLL and the device are ready.
    logic ready_n;
    logic [15:0] rst_pipe;
    logic rst;
    assign ready_n = !(pll_lock && init_done);
    always_ff @(posedge clk or posedge ready_n) begin
        if (ready_n) rst_pipe <= '1;
        else         rst_pipe <= {rst_pipe[14:0], 1'b0};
    end
    always_ff @(posedge clk) rst <= rst_pipe[15];

    // ---- loader and console ---------------------------------------------------
    logic hold, load_req, load_we, load_ready, load_rvalid;
    logic [31:0] load_addr, load_wdata, load_rdata;
    logic io_rd, io_wr, con_ready, passed, failed;
    logic [31:0] io_addr, io_wdata, io_rdata;

    localparam logic [31:0] EXIT_AD = 32'h1100_0040;         // write 1 = pass, else fail
    localparam logic [31:0] CONSOLE_AD = 32'h1100_0080;      // write a byte
    localparam logic [31:0] CONSOLE_STATUS_AD = 32'h1100_0084;   // [0] room for a byte

    assign io_rdata = (io_addr == CONSOLE_STATUS_AD) ? {31'b0, con_ready} : 32'b0;

    soc_loader #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .TIMEOUT(LOAD_TIMEOUT)) LOADER (
        .clk(clk), .rst(rst), .uart_rx(UART_RXD), .uart_tx(UART_TXD),
        .hold(hold), .load_req(load_req), .load_we(load_we), .load_addr(load_addr),
        .load_wdata(load_wdata), .load_ready(load_ready), .load_rvalid(load_rvalid),
        .load_rdata(load_rdata),
        .con_wr(io_wr && io_addr == CONSOLE_AD), .con_data(io_wdata[7:0]), .con_ready(con_ready),
        .exit_wr(io_wr && io_addr == EXIT_AD), .exit_ok(io_wdata == 32'd1),
        .passed(passed), .failed(failed)
    );

    // ---- Athena + chilliTPU ---------------------------------------------------
    logic bus_error;
    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [7:0] awlen, arlen;
    logic [2:0] awsize, arsize;
    logic [1:0] awburst, arburst, bresp, rresp;
    logic [3:0] wstrb;
    logic awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    logic arvalid, arready, rlast, rvalid, rready;

    athena_tpu_soc SOC (
        .clk(clk), .rst(rst),
        .hold(hold), .load_req(load_req), .load_we(load_we), .load_addr(load_addr),
        .load_wdata(load_wdata), .load_ready(load_ready), .load_rvalid(load_rvalid),
        .load_rdata(load_rdata),
        .io_rd(io_rd), .io_wr(io_wr), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata),
        .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize), .m_axi_awburst(awburst),
        .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wlast(wlast), .m_axi_wvalid(wvalid),
        .m_axi_wready(wready), .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(arsize), .m_axi_arburst(arburst),
        .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rlast(rlast), .m_axi_rvalid(rvalid),
        .m_axi_rready(rready),
        .bus_error(bus_error)
    );

    axi_sram #(.BYTES(256 * 1024)) MEMORY (
        .clk(clk), .rst(rst),
        .awaddr(awaddr), .awlen(awlen), .awsize(awsize), .awburst(awburst), .awvalid(awvalid),
        .awready(awready), .wdata(wdata), .wstrb(wstrb), .wlast(wlast), .wvalid(wvalid),
        .wready(wready), .bresp(bresp), .bvalid(bvalid), .bready(bready),
        .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst), .arvalid(arvalid),
        .arready(arready), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid),
        .rready(rready)
    );

    // ---- LEDs -----------------------------------------------------------------
    logic [25:0] blink;
    always_ff @(posedge clk) begin
        if (rst) begin
            blink <= '0;
            {LED3, LED2, LED1, LED0} <= '0;
        end else begin
            blink <= blink + 26'd1;
            LED0 <= blink[25];
            LED1 <= !hold;
            LED2 <= passed;
            LED3 <= failed || bus_error;
        end
    end
endmodule

`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Simulation model of external memory: an AXI4 slave, 32-bit data, INCR bursts.
//   latency   cycles from an accepted read address to its first word, and from
//             a complete write to its response
//   jitter    if not 0, ready signals, words and responses also wait randomly,
//             0 to jitter cycles each
// Reports (errors) anything that breaks the AXI rules it depends on: a valid
// that drops or changes before ready, a burst past a 4 KB page, a wrong WLAST,
// an address outside the memory.
//////////////////////////////////////////////////////////////////////////////////
module axi_ram #(
    parameter int BYTES = 256 * 1024,
    parameter logic [31:0] BASE = 32'h8000_0000,
    parameter FILE = ""
) (
    input  logic clk, input logic rst,
    input  int latency, input int jitter,
    output int errors,
    input  logic [31:0] awaddr, input logic [7:0] awlen, input logic [2:0] awsize, input logic [1:0] awburst,
    input  logic awvalid, output logic awready,
    input  logic [31:0] wdata, input logic [3:0] wstrb, input logic wlast, input logic wvalid, output logic wready,
    output logic [1:0] bresp, output logic bvalid, input logic bready,
    input  logic [31:0] araddr, input logic [7:0] arlen, input logic [2:0] arsize, input logic [1:0] arburst,
    input  logic arvalid, output logic arready,
    output logic [31:0] rdata, output logic [1:0] rresp, output logic rlast, output logic rvalid, input logic rready
);
    localparam int WORDS = BYTES / 4;
    logic [31:0] mem [0:WORDS-1];
    initial if (FILE != "") $readmemh(FILE, mem);

    function automatic int extra();
        return jitter == 0 ? 0 : int'($urandom_range(jitter));
    endfunction
    task automatic err(input string what);
        errors <= errors + 1;
        if (errors < 10) $display("ASSERT_FAIL axi_ram: %s", what);
    endtask
    task automatic check(input logic [31:0] a, input logic [7:0] len, input logic [2:0] size, input logic [1:0] kind);
        if (size != 3'd2 || kind != 2'b01 || a[1:0] != 0) err("unsupported size, burst type or alignment");
        if ((32'(a[11:0]) + 32'(len) * 4) > 32'd4095) err("burst crosses a 4 KB page");
        if (a < BASE || a - BASE + 32'(len) * 4 >= BYTES) err($sformatf("address 0x%08x outside the memory", a));
    endtask

    // ---- reads
    logic r_busy;
    logic [31:0] r_addr;
    logic [7:0] r_left;
    int r_wait;
    assign rvalid = r_busy && r_wait == 0;
    assign rdata = rvalid ? mem[(r_addr - BASE) >> 2] : 32'hDEAD_BEEF;
    assign rlast = r_left == 0;
    assign rresp = 2'b00;
    // ---- writes
    logic aw_have, w_have;
    logic [31:0] w_addr;
    int w_wait;
    assign bvalid = aw_have && w_have && w_wait == 0;
    assign bresp = 2'b00;

    logic ar_w, aw_w, wd_w;
    logic [39:0] ar_p, aw_p;
    logic [36:0] wd_p;

    initial errors = 0;
    always_ff @(posedge clk) begin
        if (rst) begin
            r_busy <= 0; aw_have <= 0; w_have <= 0; arready <= 0; awready <= 0; wready <= 0;
            r_wait <= 0; w_wait <= 0; ar_w <= 0; aw_w <= 0; wd_w <= 0;
        end else begin
            arready <= !(arvalid && arready) && !r_busy && extra() == 0;
            awready <= !(awvalid && awready) && !aw_have && extra() == 0;
            wready <= !(wvalid && wready) && !w_have && extra() == 0;

            if (arvalid && arready) begin
                check(araddr, arlen, arsize, arburst);
                r_busy <= 1; r_addr <= araddr; r_left <= arlen; r_wait <= latency + extra();
            end else if (r_wait != 0) r_wait <= r_wait - 1;
            else if (rvalid && rready) begin
                r_addr <= r_addr + 4; r_left <= r_left - 1; r_wait <= extra();
                if (rlast) r_busy <= 0;
            end

            if (w_wait != 0) w_wait <= w_wait - 1;
            if (awvalid && awready) begin
                check(awaddr, awlen, awsize, awburst);
                if (awlen != 0) err("write burst: this model takes single writes");
                aw_have <= 1; w_addr <= awaddr; w_wait <= latency + extra();
            end
            if (wvalid && wready) begin
                if (!wlast) err("WLAST low on the last beat");
                w_have <= 1; wd_p <= {wlast, wstrb, wdata}; w_wait <= latency + extra();
            end
            if (bvalid && bready) begin
                for (int i = 0; i < 4; i++)
                    if (wd_p[32 + i]) mem[(w_addr - BASE) >> 2][i*8 +: 8] <= wd_p[i*8 +: 8];
                aw_have <= 0; w_have <= 0;
            end

            if (ar_w && !(arvalid && {arlen, araddr} == ar_p)) err("AR changed before ready");
            if (aw_w && !(awvalid && {awlen, awaddr} == aw_p)) err("AW changed before ready");
            if (wd_w && !(wvalid && {wlast, wstrb, wdata} == wd_c)) err("W changed before ready");
            ar_w <= arvalid && !arready; ar_p <= {arlen, araddr};
            aw_w <= awvalid && !awready; aw_p <= {awlen, awaddr};
            wd_w <= wvalid && !wready;
        end
        wd_c <= {wlast, wstrb, wdata};
    end
    logic [36:0] wd_c;
endmodule

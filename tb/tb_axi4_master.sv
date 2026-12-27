`timescale 1ns / 1ps
// Random test of axi4_master against axi_ram: single reads, line bursts and
// byte-strobed writes from a driver that follows the core's XMEM rules, checked
// against a model, with memory from fast to slow and irregular. With ONCHIP_RAM
// the memory is rtl/axi_sram.sv, which has one fixed speed.
module tb_axi4_master;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic [2:0] len = 0;
    logic req = 0, we = 0, ready, rvalid, idle, bus_error;
    logic [31:0] addr = 0, wdata = 0, rdata;
    logic [3:0] wstrb = 0;
    logic [31:0] awaddr, axi_wdata, araddr, axi_rdata;
    logic [7:0] awlen, arlen;
    logic [2:0] awsize, arsize;
    logic [1:0] awburst, arburst, bresp, rresp;
    logic [3:0] axi_wstrb;
    logic awvalid, awready, wlast, wvalid, wready, bvalid, bready, arvalid, arready, rlast, axi_rvalid, rready;
    int latency = 0, jitter = 0, ram_errors, errors = 0;

    axi4_master dut (.*, .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(awsize), .m_axi_awburst(awburst),
        .m_axi_awvalid(awvalid), .m_axi_awready(awready), .m_axi_wdata(axi_wdata), .m_axi_wstrb(axi_wstrb),
        .m_axi_wlast(wlast), .m_axi_wvalid(wvalid), .m_axi_wready(wready), .m_axi_bresp(bresp), .m_axi_bvalid(bvalid),
        .m_axi_bready(bready), .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(arsize), .m_axi_arburst(arburst),
        .m_axi_arvalid(arvalid), .m_axi_arready(arready), .m_axi_rdata(axi_rdata), .m_axi_rresp(rresp), .m_axi_rlast(rlast),
        .m_axi_rvalid(axi_rvalid), .m_axi_rready(rready));
`ifdef ONCHIP_RAM                     // the synthesizable memory in place of the model
    assign ram_errors = 0;
    axi_sram #(.BYTES(8192)) RAM (.*, .wdata(axi_wdata), .wstrb(axi_wstrb), .rdata(axi_rdata), .rvalid(axi_rvalid));
`else
    axi_ram #(.BYTES(8192)) RAM (.*, .errors(ram_errors), .wdata(axi_wdata), .wstrb(axi_wstrb), .rdata(axi_rdata), .rvalid(axi_rvalid));
`endif

    logic [31:0] model [0:2047];

    // Drives and samples on the falling edge, away from the design's updates.
    task automatic access(input logic w, input logic [2:0] b, input logic [31:0] a, input logic [31:0] d, input logic [3:0] s);
        int got, want, guard;
        got = 0; want = int'(b) + 1; guard = 0;
        req = 1; we = w; len = b; addr = a; wdata = d; wstrb = s;
        while (!ready) @(negedge clk);
        @(negedge clk);
        req = 0; addr = $urandom; wdata = $urandom;
        if (w) begin
            for (int i = 0; i < 4; i++) if (s[i]) model[a[12:2]][i*8 +: 8] = d[i*8 +: 8];
        end else while (got < want) begin
            if (rvalid) begin
                if (rdata !== model[a[12:2] + 11'(got)]) begin
                    errors++;
                    if (errors < 10) $display("ERROR read 0x%08x beat %0d got 0x%08x want 0x%08x", a, got, rdata, model[a[12:2] + 11'(got)]);
                end
                got++;
            end
            if (++guard > 5000) $fatal(1, "read did not finish");
            @(negedge clk);
        end
    endtask

    initial begin
        int kind, n_w, n_r, n_b;
        logic [31:0] a;
        n_w = 0; n_r = 0; n_b = 0;
        for (int i = 0; i < 2048; i++) begin RAM.mem[i] = $urandom; model[i] = RAM.mem[i]; end
        repeat (4) @(negedge clk);
        rst = 0;
        @(negedge clk);
        for (int n = 0; n < 30000; n++) begin
            if (n % 5000 == 0) begin latency = (n / 5000) * 3; jitter = (n / 5000) % 3 * 3; end
            kind = int'($urandom_range(3));
            a = 32'h8000_0000 + ($urandom_range(3) == 0 ? $urandom_range(8191) : $urandom_range(127));
            if (kind == 0) begin                // 2 to 8 words, inside the memory and one 4 KB page
                logic [2:0] l;
                l = 3'($urandom_range(7, 1));
                if (32'(a[11:2]) + 32'(l) > 1023) a[11:2] = 10'd1023 - 10'(l);
                access(0, l, a & ~32'd3, 0, 0); n_b++;
            end
            else if (kind == 1) begin access(0, 0, a & ~32'd3, 0, 0); n_r++; end
            else begin access(1, 0, a & ~32'd3, $urandom, 4'($urandom)); n_w++; end
            repeat ($urandom_range(3) == 0 ? $urandom_range(4) : 0) @(negedge clk);
        end
        while (!idle) @(negedge clk);
        repeat (2) @(negedge clk);
        for (int i = 0; i < 2048; i++) if (RAM.mem[i] !== model[i]) errors++;
        if (bus_error) errors++;
        $display("%s axi4_master: %0d bursts, %0d word reads, %0d writes, %0d errors", errors + ram_errors == 0 ? "PASS" : "FAIL",
                 n_b, n_r, n_w, errors + ram_errors);
        $finish;
    end
endmodule

`timescale 1ns / 1ps
// Random test of axi_sram as a general AXI4 slave: read and write bursts of 1 to
// 256 words, pauses on every channel, write data before or after its address,
// reads and writes at the same time, and requests it must refuse. A model says
// what every word must be. Inputs change on the falling edge and outputs are
// looked at 1 ns later, so each handshake is decided before the rising edge.
module tb_axi_sram;
    localparam int WORDS = 2048;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic [31:0] awaddr = 0, wdata = 0, araddr = 0, rdata;
    logic [7:0] awlen = 0, arlen = 0;
    logic [2:0] awsize = 2, arsize = 2;
    logic [1:0] awburst = 1, arburst = 1, bresp, rresp;
    logic [3:0] wstrb = 0;
    logic awvalid = 0, awready, wlast = 0, wvalid = 0, wready, bvalid, bready = 0;
    logic arvalid = 0, arready, rlast, rvalid, rready = 0;

    axi_sram #(.BYTES(WORDS * 4)) dut (.*);

    logic [31:0] model [0:WORDS-1];
    int errors = 0, slow = 0;
    int n_read = 0, n_write = 0, n_bad = 0, n_both = 0;

    task automatic err(input string what);
        errors++;
        if (errors < 10) $display("ERROR %0t: %s", $time, what);
    endtask
    task automatic pause();
        if (slow != 0 && $urandom_range(1) == 0) repeat (int'($urandom_range(slow))) @(negedge clk);
    endtask

    // A response that is waiting must not change.
    logic r_w = 0, b_w = 0;
    logic [34:0] r_p = 0;
    logic [1:0] b_p = 0;
    always @(negedge clk) begin
        #2;
        if (r_w && !(rvalid && {rlast, rresp, rdata} == r_p)) err("R changed before ready");
        if (b_w && !(bvalid && bresp == b_p)) err("B changed before ready");
        r_w = !rst && rvalid && !rready; r_p = {rlast, rresp, rdata};
        b_w = !rst && bvalid && !bready; b_p = bresp;
    end

    // kind: 0 good, 1 outside the memory, 2 wrong size, 3 wrong burst type
    task automatic do_read(input logic [31:0] a, input int beats, input int kind);
        int g;
        g = 0;
        pause();
        araddr = a; arlen = 8'(beats - 1); arsize = kind == 2 ? 3'd1 : 3'd2; arburst = kind == 3 ? 2'b00 : 2'b01; arvalid = 1;
        #1;
        while (!arready) begin @(negedge clk); #1; if (++g > 5000) $fatal(1, "no ARREADY"); end
        @(negedge clk);
        arvalid = 0; araddr = $urandom; arlen = 8'($urandom); arsize = 3'($urandom); arburst = 2'($urandom);
        for (int i = 0; i < beats; i++) begin
            pause();
            rready = 1;
            #1;
            while (!rvalid) begin @(negedge clk); #1; if (++g > 5000) $fatal(1, "no RVALID"); end
            if (rlast != (i == beats - 1)) err($sformatf("RLAST wrong on beat %0d of %0d", i, beats));
            if (rresp != (kind == 0 ? 2'b00 : 2'b10)) err("RRESP wrong");
            if (kind == 0 && rdata !== model[a[12:2] + 11'(i)])
                err($sformatf("read 0x%08x beat %0d got 0x%08x want 0x%08x", a, i, rdata, model[a[12:2] + 11'(i)]));
            @(negedge clk);
            if (slow != 0) rready = 0;
        end
        rready = 0;
        n_read++;
    endtask

    task automatic do_write(input logic [31:0] a, input int beats, input int kind);
        fork
            begin
                int g;
                g = 0;
                pause();
                awaddr = a; awlen = 8'(beats - 1); awsize = kind == 2 ? 3'd1 : 3'd2; awburst = kind == 3 ? 2'b10 : 2'b01; awvalid = 1;
                #1;
                while (!awready) begin @(negedge clk); #1; if (++g > 5000) $fatal(1, "no AWREADY"); end
                @(negedge clk);
                awvalid = 0; awaddr = $urandom; awsize = 3'($urandom); awburst = 2'($urandom);
            end
            begin
                int g;
                g = 0;
                for (int i = 0; i < beats; i++) begin
                    pause();
                    wdata = $urandom; wstrb = 4'($urandom); wlast = (i == beats - 1); wvalid = 1;
                    #1;
                    while (!wready) begin @(negedge clk); #1; if (++g > 5000) $fatal(1, "no WREADY"); end
                    if (kind == 0)
                        for (int b = 0; b < 4; b++) if (wstrb[b]) model[a[12:2] + 11'(i)][b*8 +: 8] = wdata[b*8 +: 8];
                    @(negedge clk);
                    wvalid = 0;
                end
            end
        join
        begin
            int g;
            g = 0;
            pause();
            bready = 1;
            #1;
            while (!bvalid) begin @(negedge clk); #1; if (++g > 5000) $fatal(1, "no BVALID"); end
            if (bresp != (kind == 0 ? 2'b00 : 2'b10)) err("BRESP wrong");
            @(negedge clk);
            bready = 0;
        end
        n_write++;
    endtask

    function automatic int pick_beats();
        case ($urandom_range(5))
            0, 1: return 1;
            2, 3: return 8;
            4: return int'($urandom_range(16, 1));
            default: return int'($urandom_range(256, 1));
        endcase
    endfunction
    // A burst inside one 4 KB page; page 0 or 1.
    function automatic logic [31:0] pick_addr(input int page, input int beats);
        int span;
        span = $urandom_range(1) == 0 ? 40 : 1024;          // half the time, a small area
        if (span < beats) span = 1024;
        return 32'h8000_0000 + 32'(page * 4096) + 32'($urandom_range(32'(span - beats))) * 4;
    endfunction

    initial begin
        for (int i = 0; i < WORDS; i++) begin dut.mem[i] = $urandom; model[i] = dut.mem[i]; end
        repeat (4) @(negedge clk);
        rst = 0;
        for (int n = 0; n < 20000; n++) begin
            int beats, beats2, kind, page;
            if (n % 4000 == 0) slow = (n / 4000) * 2;
            beats = pick_beats(); beats2 = pick_beats(); page = int'($urandom_range(1));
            kind = $urandom_range(15) == 0 ? int'($urandom_range(3, 1)) : 0;
            if (kind != 0) begin
                logic [31:0] a;
                a = pick_addr(page, beats);
                if (kind == 1) a = $urandom_range(1) == 0 ? a + 32'h2000 : a - 32'h2000;
                if ($urandom_range(1) == 0) do_read(a, beats, kind); else do_write(a, beats, kind);
                n_bad++;
            end else case ($urandom_range(2))
                0: do_read(pick_addr(page, beats), beats, 0);
                1: do_write(pick_addr(page, beats), beats, 0);
                default: begin      // both at once, on different pages
                    fork
                        do_read(pick_addr(page, beats), beats, 0);
                        do_write(pick_addr(1 - page, beats2), beats2, 0);
                    join
                    n_both++;
                end
            endcase
        end
        repeat (2) @(negedge clk);
        for (int i = 0; i < WORDS; i++) if (dut.mem[i] !== model[i]) err($sformatf("word %0d wrong at the end", i));
        $display("%s axi_sram: %0d read and %0d write bursts, %0d together, %0d refused, %0d errors",
                 errors == 0 ? "PASS" : "FAIL", n_read, n_write, n_both, n_bad, errors);
        $finish;
    end
endmodule

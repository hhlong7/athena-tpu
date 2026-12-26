`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Random test of axil_master: a core-side driver that follows Athena's device
// bus rules against an AXI4-Lite slave with random delays and some error
// responses. Checks data against a model, one AXI transaction per request, and
// that every valid signal holds until it is accepted.
//////////////////////////////////////////////////////////////////////////////////
module tb_axil_master;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic req_rd = 0, req_wr = 0, ready, bus_error;
    logic [11:0] req_addr = 0;
    logic [31:0] req_wdata = 0, rdata;
    logic [1:0] req_size = 2;
    logic [11:0] awaddr, araddr;
    logic awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
    logic [31:0] wdata, s_rdata;
    logic [3:0] wstrb;
    logic [1:0] bresp, rresp;

    axil_master #(.ADDR_W(12)) dut (
        .clk, .rst, .req_rd, .req_wr, .req_addr, .req_wdata, .req_size, .ready, .rdata, .bus_error,
        .m_axi_awaddr(awaddr), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
        .m_axi_wdata(wdata), .m_axi_wstrb(wstrb), .m_axi_wvalid(wvalid), .m_axi_wready(wready),
        .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
        .m_axi_araddr(araddr), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
        .m_axi_rdata(s_rdata), .m_axi_rresp(rresp), .m_axi_rvalid(rvalid), .m_axi_rready(rready)
    );

    int errors = 0, n_wr = 0, n_rd = 0, slow = 0;
    logic inject_error = 0;
    logic [31:0] mem [0:1023], model [0:1023];

    // ---- slave: random ready and response delays ---------------------------
    logic aw_have = 0, w_have = 0, ar_have = 0;
    logic [11:0] aw_q, ar_q;
    logic [31:0] w_q;
    logic [3:0] strb_q;

    function automatic logic chance();     // slower slave when slow is larger
        return ($urandom % (slow + 1)) == 0;
    endfunction

    always @(posedge clk) begin
        awready <= !rst && chance();
        wready <= !rst && chance();
        arready <= !rst && chance();
        if (rst) begin
            bvalid <= 0; rvalid <= 0; aw_have <= 0; w_have <= 0; ar_have <= 0;
        end else begin
            if (awvalid && awready) begin
                if (aw_have) begin errors++; $display("ERROR second write address"); end
                aw_have <= 1; aw_q <= awaddr;
            end
            if (wvalid && wready) begin
                if (w_have) begin errors++; $display("ERROR second write data"); end
                w_have <= 1; w_q <= wdata; strb_q <= wstrb;
            end
            if (arvalid && arready) begin
                if (ar_have) begin errors++; $display("ERROR second read address"); end
                ar_have <= 1; ar_q <= araddr;
            end
            if (aw_have && w_have && !bvalid && chance()) begin
                for (int i = 0; i < 4; i++) if (strb_q[i]) mem[aw_q[11:2]][i*8 +: 8] <= w_q[i*8 +: 8];
                bvalid <= 1; bresp <= inject_error ? 2'b10 : 2'b00;
                n_wr++;
            end
            if (bvalid && bready) begin bvalid <= 0; aw_have <= 0; w_have <= 0; end
            if (ar_have && !rvalid && chance()) begin
                rvalid <= 1; s_rdata <= mem[ar_q[11:2]]; rresp <= inject_error ? 2'b10 : 2'b00;
                n_rd++;
            end
            if (rvalid && rready) begin rvalid <= 0; ar_have <= 0; s_rdata <= $urandom; end
        end
    end

    // ---- valid must hold, with its payload, until ready --------------------
    logic aw_w = 0, w_w = 0, ar_w = 0;
    logic [11:0] aw_p, ar_p;
    logic [35:0] w_p;
    always @(posedge clk) begin
        if (!rst) begin
            if (aw_w && !(awvalid && awaddr == aw_p)) begin errors++; $display("ERROR AW dropped"); end
            if (w_w && !(wvalid && {wstrb, wdata} == w_p)) begin errors++; $display("ERROR W dropped"); end
            if (ar_w && !(arvalid && araddr == ar_p)) begin errors++; $display("ERROR AR dropped"); end
        end
        aw_w <= !rst && awvalid && !awready; aw_p <= awaddr;
        w_w <= !rst && wvalid && !wready; w_p <= {wstrb, wdata};
        ar_w <= !rst && arvalid && !arready; ar_p <= araddr;
    end

    // ---- core side ------------------------------------------------------------
    task automatic access(input logic wr, input logic [11:0] a, input logic [31:0] d, input logic [1:0] sz);
        int guard = 0;
        req_wr <= wr; req_rd <= !wr; req_addr <= a; req_wdata <= d; req_size <= sz;
        do begin
            @(posedge clk);
            if (++guard > 5000) begin $display("ERROR no answer"); $fatal(1); end
        end while (!ready);
        if (wr) begin
            for (int i = 0; i < (1 << sz); i++) model[a[11:2]][(32'(a[1:0]) + i)*8 +: 8] = d[i*8 +: 8];
        end else if (rdata !== model[a[11:2]]) begin
            errors++;
            $display("ERROR read 0x%03x got 0x%08x want 0x%08x", a, rdata, model[a[11:2]]);
        end
        req_wr <= 0; req_rd <= 0;
    endtask

    initial begin
        int wr_count, rd_count;
        logic [1:0] sz;
        logic [11:0] a;
        logic wr;
        wr_count = 0; rd_count = 0;
        for (int i = 0; i < 1024; i++) begin mem[i] = $urandom; model[i] = mem[i]; end
        repeat (4) @(posedge clk);
        rst <= 0;
        @(posedge clk);
        for (int n = 0; n < 40000; n++) begin
            if (n % 5000 == 0) slow = (n / 5000);
            wr = 1'($urandom);
            sz = wr ? 2'($urandom % 3) : 2'd2;
            a = 12'($urandom % 64);                 // few addresses: many read-after-write
            a = (sz == 2) ? {a[11:2], 2'b00} : (sz == 1) ? {a[11:1], 1'b0} : a;
            access(wr, a, $urandom, sz);
            if (wr) wr_count++; else rd_count++;
            repeat (($urandom % 4 == 0) ? $urandom % 5 : 0) @(posedge clk);
        end
        repeat (20) @(posedge clk);
        if (n_wr != wr_count || n_rd != rd_count) begin
            errors++;
            $display("ERROR transactions: AXI %0d/%0d, requests %0d/%0d", n_wr, n_rd, wr_count, rd_count);
        end
        if (bus_error) begin errors++; $display("ERROR bus_error without an error response"); end
        inject_error = 1; access(0, 12'h010, 0, 2); inject_error = 0;
        access(0, 12'h014, 0, 2);
        if (!bus_error) begin errors++; $display("ERROR error response not reported"); end
        for (int i = 0; i < 1024; i++) if (mem[i] !== model[i]) begin errors++; $display("ERROR memory word %0d", i); end
        $display("%s axil_master: %0d writes, %0d reads, %0d errors", errors ? "FAIL" : "PASS", wr_count, rd_count, errors);
        $finish;
    end
endmodule

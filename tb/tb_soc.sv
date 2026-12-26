`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Runs a program (Test_All.mem in the working directory) on athena_tpu_soc.
//   0x1100_0080 write: console byte      0x1100_0084 read: console ready (1)
//   0x1100_0040 write: 1 = pass, anything else = fail; ends the run
// Also checks that every AXI valid holds, with its payload, until ready, and
// that the core never changes a device request that is still waiting.
//////////////////////////////////////////////////////////////////////////////////
module tb_soc;
    parameter int TPU_VARIANT = 2;

    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic io_rd, io_wr, bus_error;
    logic [31:0] io_addr, io_wdata, io_rdata;

    logic [31:0] m_axi_awaddr;
    logic [7:0] m_axi_awlen;
    logic [2:0] m_axi_awsize;
    logic [1:0] m_axi_awburst;
    logic m_axi_awvalid;
    logic [31:0] m_axi_wdata;
    logic [3:0] m_axi_wstrb;
    logic m_axi_wlast;
    logic m_axi_wvalid;
    logic m_axi_bready;
    logic [31:0] m_axi_araddr;
    logic [7:0] m_axi_arlen;
    logic [2:0] m_axi_arsize;
    logic [1:0] m_axi_arburst;
    logic m_axi_arvalid;
    logic m_axi_rready;
    logic m_axi_awready;
    logic m_axi_wready;
    logic [1:0] m_axi_bresp;
    logic m_axi_bvalid;
    logic m_axi_arready;
    logic [31:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    logic m_axi_rlast;
    logic m_axi_rvalid;

    // External memory: XMem.mem in the working directory. +MEM_LATENCY=n cycles
    // to the first word of a read and to a write response (default 10), and
    // +MEM_JITTER=n more, at random, on every handshake (default 0).
    int mem_latency = 10, mem_jitter = 0, mem_errors;
    initial begin
        void'($value$plusargs("MEM_LATENCY=%d", mem_latency));
        void'($value$plusargs("MEM_JITTER=%d", mem_jitter));
    end
`ifdef ONCHIP_RAM     // the synthesizable on-chip memory instead of the model
    assign mem_errors = 0;
    axi_sram #(.BYTES(256 * 1024), .FILE("XMem.mem")) MEM (
        .clk(clk), .rst(rst),
        .awaddr(m_axi_awaddr), .awlen(m_axi_awlen), .awsize(m_axi_awsize), .awburst(m_axi_awburst), .awvalid(m_axi_awvalid), .wdata(m_axi_wdata), .wstrb(m_axi_wstrb), .wlast(m_axi_wlast), .wvalid(m_axi_wvalid), .bready(m_axi_bready), .araddr(m_axi_araddr), .arlen(m_axi_arlen), .arsize(m_axi_arsize), .arburst(m_axi_arburst), .arvalid(m_axi_arvalid), .rready(m_axi_rready), .awready(m_axi_awready), .wready(m_axi_wready), .bresp(m_axi_bresp), .bvalid(m_axi_bvalid), .arready(m_axi_arready), .rdata(m_axi_rdata), .rresp(m_axi_rresp), .rlast(m_axi_rlast), .rvalid(m_axi_rvalid)
    );
`else
    axi_ram #(.BYTES(256 * 1024), .FILE("XMem.mem")) MEM (
        .clk(clk), .rst(rst), .latency(mem_latency), .jitter(mem_jitter), .errors(mem_errors),
        .awaddr(m_axi_awaddr), .awlen(m_axi_awlen), .awsize(m_axi_awsize), .awburst(m_axi_awburst), .awvalid(m_axi_awvalid), .wdata(m_axi_wdata), .wstrb(m_axi_wstrb), .wlast(m_axi_wlast), .wvalid(m_axi_wvalid), .bready(m_axi_bready), .araddr(m_axi_araddr), .arlen(m_axi_arlen), .arsize(m_axi_arsize), .arburst(m_axi_arburst), .arvalid(m_axi_arvalid), .rready(m_axi_rready), .awready(m_axi_awready), .wready(m_axi_wready), .bresp(m_axi_bresp), .bvalid(m_axi_bvalid), .arready(m_axi_arready), .rdata(m_axi_rdata), .rresp(m_axi_rresp), .rlast(m_axi_rlast), .rvalid(m_axi_rvalid)
    );
`endif

    athena_tpu_soc #(.TPU_VARIANT(TPU_VARIANT)) dut (
        .hold(1'b0), .load_req(1'b0), .load_we(1'b0), .load_addr(32'b0), .load_wdata(32'b0),
        .load_ready(), .load_rvalid(), .load_rdata(), .*);

    assign io_rdata = (io_addr == 32'h1100_0084) ? 32'd1 : 32'd0;

    longint cycle = 0, max_cycles = 20_000_000;
    longint mem_bursts = 0, mem_words = 0, mem_writes = 0;
    longint tpu_reads = 0, tpu_writes = 0, tpu_wait = 0, squashed_reads = 0, squashed_hold = 0;
    int errors = 0;

    logic aw_w, w_w, ar_w, req_w;
    logic [11:0] aw_p, ar_p;
    logic [35:0] w_p;
    logic [67:0] req, req_p;
    assign req = {dut.bus_rd, dut.bus_wr, dut.bus_size, dut.bus_addr, dut.bus_wr ? dut.bus_wdata : 32'b0};

    task automatic err(input string what);
        errors++;
        if (errors < 10) $display("ASSERT_FAIL cycle %0d: %s", cycle, what);
    endtask

    initial begin
        void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
        repeat (5) @(posedge clk);
        rst <= 0;
    end

    always @(posedge clk) begin
        cycle <= cycle + 1;
        aw_w <= !rst && dut.awvalid && !dut.awready; aw_p <= dut.awaddr;
        w_w <= !rst && dut.wvalid && !dut.wready; w_p <= {dut.wstrb, dut.wdata};
        ar_w <= !rst && dut.arvalid && !dut.arready; ar_p <= dut.araddr;
        req_w <= !rst && (dut.bus_rd || dut.bus_wr) && !dut.bus_ready; req_p <= req;
        if (!rst) begin
            if (aw_w && !(dut.awvalid && dut.awaddr == aw_p)) err("AW changed before ready");
            if (w_w && !(dut.wvalid && {dut.wstrb, dut.wdata} == w_p)) err("W changed before ready");
            if (ar_w && !(dut.arvalid && dut.araddr == ar_p)) err("AR changed before ready");
            if (req_w && req != req_p) err("device request changed while waiting");
            if (m_axi_arvalid && m_axi_arready) begin
                if (m_axi_arlen == 8'd7) mem_bursts <= mem_bursts + 1; else mem_words <= mem_words + 1;
            end
            if (m_axi_bvalid && m_axi_bready) mem_writes <= mem_writes + 1;
            if (req_w) tpu_wait <= tpu_wait + 1;
            if (dut.arvalid && dut.arready) tpu_reads <= tpu_reads + 1;
            if (dut.bvalid && dut.bready) tpu_writes <= tpu_writes + 1;
            if (dut.bus_rd && dut.tpu_sel && dut.CPU.OTTER_LSU.ld.squashed) begin
                if (dut.tpu_ready) squashed_reads <= squashed_reads + 1;
                if (!dut.CPU.OTTER_LSU.sb_empty) squashed_hold <= squashed_hold + 1;
            end
            if (io_wr && io_addr == 32'h1100_0080) $write("%c", io_wdata[7:0]);
            if (io_wr && io_addr == 32'h1100_0040) begin
                if (bus_error) err("AXI error response");
                $display("[memory] line_bursts=%0d word_reads=%0d writes=%0d", mem_bursts, mem_words, mem_writes);
                $display("[bus] writes=%0d reads=%0d wait_cycles=%0d cancelled_reads=%0d cancelled_with_store_waiting=%0d",
                         tpu_writes, tpu_reads, tpu_wait, squashed_reads, squashed_hold);
                $display("%s after %0d cycles (code %0d, %0d bus errors)",
                         (io_wdata == 1 && errors + mem_errors == 0) ? "TB PASS" : "TB FAIL", cycle, io_wdata, errors + mem_errors);
                $finish;
            end
            if (cycle > max_cycles) begin
                $display("TB FAIL timeout, pc 0x%08x", dut.CPU.pc_out);
                $finish;
            end
        end
    end
endmodule

`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: athena_tpu_soc
// Description:
//   Athena (RISC-V CPU) controlling chilliTPU (INT8 systolic array) over
//   AXI4-Lite, on one clock, with Athena's external memory as an AXI4 master
//   (m_axi_*) for a DDR controller or, in simulation, tb/axi_ram.sv.
//
//   0x0000_0000  64 KB program and data memory (inside Athena)
//   0x0200_xxxx  machine timer (inside Athena)
//   0x1200_0000  chilliTPU registers, 4 KB (chilliTPU docs/regmap.md)
//   0x1200_1000  DMA engine that feeds chilliTPU from external memory (tpu_dma.sv)
//   0x8000_0000  external data memory, cached, over m_axi_*
//   others       the io_* bus: board devices, which answer in one cycle
//
//   hold keeps Athena and chilliTPU in reset while a loader reads and writes the
//   two memories, one word per load_req, at the addresses above. A request is
//   taken when load_ready is high; a read's word comes later with load_rvalid.
//   Keep load_addr until then.
//   Tie hold and load_* low when there is no loader.
//////////////////////////////////////////////////////////////////////////////////
module athena_tpu_soc #(
    parameter int TPU_VARIANT = 2
) (
    input  logic clk,
    input  logic rst,

    input  logic        hold,
    input  logic        load_req,
    input  logic        load_we,
    input  logic [31:0] load_addr,
    input  logic [31:0] load_wdata,
    output logic        load_ready,
    output logic        load_rvalid,
    output logic [31:0] load_rdata,

    output logic        io_rd,
    output logic        io_wr,
    output logic [31:0] io_addr,
    output logic [31:0] io_wdata,
    input  logic [31:0] io_rdata,       // same cycle as io_rd

    output logic [31:0] m_axi_awaddr,
    output logic [7:0] m_axi_awlen,
    output logic [2:0] m_axi_awsize,
    output logic [1:0] m_axi_awburst,
    output logic m_axi_awvalid,
    output logic [31:0] m_axi_wdata,
    output logic [3:0] m_axi_wstrb,
    output logic m_axi_wlast,
    output logic m_axi_wvalid,
    output logic m_axi_bready,
    output logic [31:0] m_axi_araddr,
    output logic [7:0] m_axi_arlen,
    output logic [2:0] m_axi_arsize,
    output logic [1:0] m_axi_arburst,
    output logic m_axi_arvalid,
    output logic m_axi_rready,
    input  logic m_axi_awready,
    input  logic m_axi_wready,
    input  logic [1:0] m_axi_bresp,
    input  logic m_axi_bvalid,
    input  logic m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [1:0] m_axi_rresp,
    input  logic m_axi_rlast,
    input  logic m_axi_rvalid,

    output logic        bus_error       // an AXI error response on either bus
);
    localparam logic [31:0] TPU_BASE = 32'h1200_0000;

    logic        bus_rd, bus_wr, bus_ready;
    logic [31:0] bus_addr, bus_wdata, bus_rdata;
    logic [1:0]  bus_size;

    localparam logic [31:0] DMA_BASE = 32'h1200_1000;

    logic        tpu_sel, tpu_ready, dma_sel, dma_busy, dma_irq;
    logic [31:0] dma_reg_rdata;
    logic [31:0] tpu_rdata;

    assign tpu_sel = (bus_addr[31:12] == TPU_BASE[31:12]);

    assign dma_sel = (bus_addr[31:12] == DMA_BASE[31:12]);

    // Anything that is not the TPU answers at once.
    assign bus_ready = !tpu_sel || tpu_ready;
    assign bus_rdata = tpu_sel ? tpu_rdata : dma_sel ? dma_reg_rdata : io_rdata;

    assign io_rd = bus_rd && !tpu_sel && !dma_sel;
    assign io_wr = bus_wr && !tpu_sel && !dma_sel;
    assign io_addr = bus_addr;
    assign io_wdata = bus_wdata;

    logic x_req, x_we, x_burst, x_ready, x_rvalid, x_idle;
    logic [31:0] x_addr, x_wdata, x_rdata;
    logic [3:0] x_wstrb;
    logic tpu_bus_error, mem_bus_error, dma_bus_error;

    assign bus_error = tpu_bus_error || mem_bus_error || dma_bus_error;

    // Loader: on-chip addresses go to Athena's LOAD_* port, external ones to the
    // memory port. The memory port itself is not reset by hold, so a transaction
    // in progress when hold rises still ends properly.
    logic run_rst, load_x, load_ram, load_answer, load_ram_q;
    logic [31:0] load_ram_rdata;

    assign run_rst = rst || hold;
    assign load_x = load_addr[31];
    assign load_ram = hold && load_req && load_addr[31:16] == 16'b0;
    assign load_ready = hold && (!load_x || x_ready);
    assign load_rvalid = load_x ? x_rvalid : load_answer;
    assign load_rdata = load_x ? x_rdata : load_ram_q ? load_ram_rdata : 32'b0;

    always_ff @(posedge clk) begin
        load_answer <= !rst && hold && load_req && !load_we && !load_x;
        load_ram_q <= load_ram;
    end

    logic p_req, p_we;
    logic [2:0] p_len;
    logic [31:0] p_addr, p_wdata;
    logic [3:0] p_wstrb;
    assign p_req = hold ? (load_req && load_x) : x_req;
    assign p_we = hold ? load_we : x_we;
    assign p_len = (!hold && x_burst) ? 3'd7 : 3'd0;
    assign p_addr = hold ? load_addr : x_addr;
    assign p_wdata = hold ? load_wdata : x_wdata;
    assign p_wstrb = hold ? 4'b1111 : x_wstrb;

    // Athena and the DMA engine take turns on the memory port.
    logic d_req, d_we, d_ready, d_rvalid, d_idle, inval, inval_ready;
    logic [2:0] d_len;
    logic [31:0] d_addr, d_wdata;
    logic s_req, s_we, s_ready, s_rvalid, s_idle;
    logic [2:0] s_len;
    logic [31:0] s_addr, s_wdata;
    logic [3:0] s_wstrb;

    mem_arb ARBITER (
        .clk(clk), .rst(rst),
        .req({d_req, p_req}), .we({d_we, p_we}), .len({d_len, p_len}), .addr({d_addr, p_addr}),
        .wdata({d_wdata, p_wdata}), .wstrb({4'b1111, p_wstrb}),
        .ready({d_ready, x_ready}), .rvalid({d_rvalid, x_rvalid}), .idle({d_idle, x_idle}),
        .m_req(s_req), .m_we(s_we), .m_len(s_len), .m_addr(s_addr), .m_wdata(s_wdata), .m_wstrb(s_wstrb),
        .m_ready(s_ready), .m_rvalid(s_rvalid), .m_idle(s_idle)
    );

    axi4_master MEMORY_PORT (
        .clk(clk), .rst(rst),
        .req(s_req), .we(s_we), .len(s_len), .addr(s_addr), .wdata(s_wdata), .wstrb(s_wstrb),
        .ready(s_ready), .rvalid(s_rvalid), .rdata(x_rdata), .idle(s_idle), .bus_error(mem_bus_error),
        .m_axi_awaddr(m_axi_awaddr),
        .m_axi_awlen(m_axi_awlen),
        .m_axi_awsize(m_axi_awsize),
        .m_axi_awburst(m_axi_awburst),
        .m_axi_awvalid(m_axi_awvalid),
        .m_axi_wdata(m_axi_wdata),
        .m_axi_wstrb(m_axi_wstrb),
        .m_axi_wlast(m_axi_wlast),
        .m_axi_wvalid(m_axi_wvalid),
        .m_axi_bready(m_axi_bready),
        .m_axi_araddr(m_axi_araddr),
        .m_axi_arlen(m_axi_arlen),
        .m_axi_arsize(m_axi_arsize),
        .m_axi_arburst(m_axi_arburst),
        .m_axi_arvalid(m_axi_arvalid),
        .m_axi_rready(m_axi_rready),
        .m_axi_awready(m_axi_awready),
        .m_axi_wready(m_axi_wready),
        .m_axi_bresp(m_axi_bresp),
        .m_axi_bvalid(m_axi_bvalid),
        .m_axi_arready(m_axi_arready),
        .m_axi_rdata(m_axi_rdata),
        .m_axi_rresp(m_axi_rresp),
        .m_axi_rlast(m_axi_rlast),
        .m_axi_rvalid(m_axi_rvalid)
    );

    OTTER_MCU #(.XMEM(1'b1)) CPU (
        .CLK(clk),
        .RESET(run_rst),
        .INTR(dma_irq),
        .IOBUS_IN(bus_rdata),
        .IOBUS_READY(bus_ready),
        .IOBUS_RD(bus_rd),
        .IOBUS_SIZE(bus_size),
        .IOBUS_WR(bus_wr),
        .IOBUS_OUT(bus_wdata),
        .IOBUS_ADDR(bus_addr),
        .XMEM_REQ(x_req), .XMEM_WE(x_we), .XMEM_BURST(x_burst), .XMEM_ADDR(x_addr),
        .XMEM_WDATA(x_wdata), .XMEM_WSTRB(x_wstrb), .XMEM_READY(x_ready),
        .XMEM_RVALID(x_rvalid), .XMEM_RDATA(x_rdata), .XMEM_IDLE(x_idle),
        .XMEM_INVAL(inval), .XMEM_INVAL_READY(inval_ready),
        .LOAD_EN(hold),
        .LOAD_WE(load_ram && load_we),
        .LOAD_RE(load_ram && !load_we),
        .LOAD_ADDR(load_addr),
        .LOAD_DATA(load_wdata),
        .LOAD_RDATA(load_ram_rdata)
    );

    logic [11:0] awaddr, araddr;
    logic awvalid, awready, wvalid, wready, bvalid, bready;
    logic arvalid, arready, rvalid, rready;
    logic [31:0] wdata, rdata;
    logic [3:0] wstrb;
    logic [1:0] bresp, rresp;

    // chilliTPU's registers belong to the DMA engine while it is busy. Athena's
    // accesses then wait: the engine starts from a store on this same bus, so
    // BRIDGE is idle at that moment.
    logic [11:0] b_awaddr, b_araddr, e_awaddr, e_araddr;
    logic b_awvalid, b_wvalid, b_bready, b_arvalid, b_rready, e_awvalid, e_wvalid, e_arvalid;
    logic [31:0] b_wdata, e_wdata;
    logic [3:0] b_wstrb;

    always_comb begin
        awaddr = dma_busy ? e_awaddr : b_awaddr;
        awvalid = dma_busy ? e_awvalid : b_awvalid;
        wdata = dma_busy ? e_wdata : b_wdata;
        wstrb = dma_busy ? 4'b1111 : b_wstrb;
        wvalid = dma_busy ? e_wvalid : b_wvalid;
        bready = dma_busy || b_bready;
        araddr = dma_busy ? e_araddr : b_araddr;
        arvalid = dma_busy ? e_arvalid : b_arvalid;
        rready = dma_busy || b_rready;
    end

    tpu_dma DMA (
        .clk(clk), .rst(run_rst),
        .reg_wr(bus_wr && dma_sel), .reg_addr(bus_addr[5:0]), .reg_wdata(bus_wdata),
        .reg_rdata(dma_reg_rdata), .busy(dma_busy), .irq(dma_irq),
        .mem_req(d_req), .mem_we(d_we), .mem_len(d_len), .mem_addr(d_addr), .mem_wdata(d_wdata),
        .mem_ready(d_ready), .mem_rvalid(d_rvalid), .mem_rdata(x_rdata), .mem_idle(d_idle),
        .inval(inval), .inval_ready(inval_ready),
        .cpu_read_word(x_rvalid), .cpu_write_word(p_req && p_we && x_ready),
        .cpu_waiting(p_req && x_idle && !s_ready),
        .m_axi_awaddr(e_awaddr), .m_axi_awvalid(e_awvalid), .m_axi_awready(dma_busy && awready),
        .m_axi_wdata(e_wdata), .m_axi_wvalid(e_wvalid), .m_axi_wready(dma_busy && wready),
        .m_axi_bresp(bresp), .m_axi_bvalid(dma_busy && bvalid),
        .m_axi_araddr(e_araddr), .m_axi_arvalid(e_arvalid), .m_axi_arready(dma_busy && arready),
        .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rvalid(dma_busy && rvalid),
        .bus_error(dma_bus_error)
    );

    axil_master #(.ADDR_W(12)) BRIDGE (
        .clk(clk), .rst(run_rst),
        .req_rd(bus_rd && tpu_sel && !dma_busy), .req_wr(bus_wr && tpu_sel && !dma_busy),
        .req_addr(bus_addr[11:0]), .req_wdata(bus_wdata), .req_size(bus_size),
        .ready(tpu_ready), .rdata(tpu_rdata), .bus_error(tpu_bus_error),
        .m_axi_awaddr(b_awaddr), .m_axi_awvalid(b_awvalid), .m_axi_awready(awready),
        .m_axi_wdata(b_wdata), .m_axi_wstrb(b_wstrb), .m_axi_wvalid(b_wvalid), .m_axi_wready(wready),
        .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(b_bready),
        .m_axi_araddr(b_araddr), .m_axi_arvalid(b_arvalid), .m_axi_arready(arready),
        .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rvalid(rvalid), .m_axi_rready(b_rready)
    );

    // Bus as the TPU sees it. Simulation can put random waits in between.
    logic [11:0] t_awaddr, t_araddr;
    logic t_awvalid, t_awready, t_wvalid, t_wready, t_bvalid, t_bready;
    logic t_arvalid, t_arready, t_rvalid, t_rready;
    logic [31:0] t_wdata, t_rdata;
    logic [3:0] t_wstrb;
    logic [1:0] t_bresp, t_rresp;

`ifdef SIM_AXI_DELAY
    axil_delay DELAY (
        .clk(clk), .rst(run_rst),
        .s_awaddr(awaddr), .s_awvalid(awvalid), .s_awready(awready),
        .s_wdata(wdata), .s_wstrb(wstrb), .s_wvalid(wvalid), .s_wready(wready),
        .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
        .s_araddr(araddr), .s_arvalid(arvalid), .s_arready(arready),
        .s_rdata(rdata), .s_rresp(rresp), .s_rvalid(rvalid), .s_rready(rready),
        .m_awaddr(t_awaddr), .m_awvalid(t_awvalid), .m_awready(t_awready),
        .m_wdata(t_wdata), .m_wstrb(t_wstrb), .m_wvalid(t_wvalid), .m_wready(t_wready),
        .m_bresp(t_bresp), .m_bvalid(t_bvalid), .m_bready(t_bready),
        .m_araddr(t_araddr), .m_arvalid(t_arvalid), .m_arready(t_arready),
        .m_rdata(t_rdata), .m_rresp(t_rresp), .m_rvalid(t_rvalid), .m_rready(t_rready)
    );
`else
    assign {t_awaddr, t_awvalid, t_wdata, t_wstrb, t_wvalid, t_bready} = {awaddr, awvalid, wdata, wstrb, wvalid, bready};
    assign {t_araddr, t_arvalid, t_rready} = {araddr, arvalid, rready};
    assign {awready, wready, bresp, bvalid} = {t_awready, t_wready, t_bresp, t_bvalid};
    assign {arready, rdata, rresp, rvalid} = {t_arready, t_rdata, t_rresp, t_rvalid};
`endif

    mt_top #(.VARIANT(TPU_VARIANT)) TPU (
        .clk(clk), .rst_n(!run_rst),
        .s_axi_awaddr(t_awaddr), .s_axi_awvalid(t_awvalid), .s_axi_awready(t_awready),
        .s_axi_wdata(t_wdata), .s_axi_wstrb(t_wstrb), .s_axi_wvalid(t_wvalid), .s_axi_wready(t_wready),
        .s_axi_bresp(t_bresp), .s_axi_bvalid(t_bvalid), .s_axi_bready(t_bready),
        .s_axi_araddr(t_araddr), .s_axi_arvalid(t_arvalid), .s_axi_arready(t_arready),
        .s_axi_rdata(t_rdata), .s_axi_rresp(t_rresp), .s_axi_rvalid(t_rvalid), .s_axi_rready(t_rready)
    );
endmodule

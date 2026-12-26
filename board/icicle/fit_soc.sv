// W3: Athena, chilliTPU and an on-chip memory in place of DDR, for area and speed
// after place and route (not a board design).
//
// Four pins, as in fit_athena.sv: the only free input comes from a shift register fed
// by `si`; every output is registered and XORed into `so`.
// No register relies on a power-up value: PolarFire flip-flops start unknown.

module fit_soc (
    input  logic clk,
    input  logic rst_n,
    input  logic si,
    output logic so
);
    // Reset: asserts at once, releases two clock edges after rst_n rises.
    logic rst_meta_n, rst_sync_n;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rst_sync_n, rst_meta_n} <= 2'b00;
        else        {rst_sync_n, rst_meta_n} <= {rst_meta_n, 1'b1};
    end

    // Serial in: the read data of the board devices.
    logic [31:0] in_q;
    always_ff @(posedge clk) begin
        if (!rst_sync_n) in_q <= '0;
        else             in_q <= {in_q[30:0], si};
    end

    logic        io_rd, io_wr, bus_error;
    logic [31:0] io_addr, io_wdata;

    logic [31:0] awaddr, wdata, araddr, rdata;
    logic [7:0]  awlen, arlen;
    logic [2:0]  awsize, arsize;
    logic [1:0]  awburst, arburst, bresp, rresp;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wlast, wvalid, wready, bvalid, bready;
    logic        arvalid, arready, rlast, rvalid, rready;

    athena_tpu_soc dut (
        .clk           (clk),
        .rst           (!rst_sync_n),
        .io_rd         (io_rd),
        .io_wr         (io_wr),
        .io_addr       (io_addr),
        .io_wdata      (io_wdata),
        .io_rdata      (in_q),
        .m_axi_awaddr  (awaddr),
        .m_axi_awlen   (awlen),
        .m_axi_awsize  (awsize),
        .m_axi_awburst (awburst),
        .m_axi_awvalid (awvalid),
        .m_axi_wdata   (wdata),
        .m_axi_wstrb   (wstrb),
        .m_axi_wlast   (wlast),
        .m_axi_wvalid  (wvalid),
        .m_axi_bready  (bready),
        .m_axi_araddr  (araddr),
        .m_axi_arlen   (arlen),
        .m_axi_arsize  (arsize),
        .m_axi_arburst (arburst),
        .m_axi_arvalid (arvalid),
        .m_axi_rready  (rready),
        .m_axi_awready (awready),
        .m_axi_wready  (wready),
        .m_axi_bresp   (bresp),
        .m_axi_bvalid  (bvalid),
        .m_axi_arready (arready),
        .m_axi_rdata   (rdata),
        .m_axi_rresp   (rresp),
        .m_axi_rlast   (rlast),
        .m_axi_rvalid  (rvalid),
        .bus_error     (bus_error)
    );

    // 256 KB at 0x8000_0000, the module's defaults. No initial contents.
    axi_sram mem (
        .clk     (clk),
        .rst     (!rst_sync_n),
        .awaddr  (awaddr),
        .awlen   (awlen),
        .awsize  (awsize),
        .awburst (awburst),
        .awvalid (awvalid),
        .awready (awready),
        .wdata   (wdata),
        .wstrb   (wstrb),
        .wlast   (wlast),
        .wvalid  (wvalid),
        .wready  (wready),
        .bresp   (bresp),
        .bvalid  (bvalid),
        .bready  (bready),
        .araddr  (araddr),
        .arlen   (arlen),
        .arsize  (arsize),
        .arburst (arburst),
        .arvalid (arvalid),
        .arready (arready),
        .rdata   (rdata),
        .rresp   (rresp),
        .rlast   (rlast),
        .rvalid  (rvalid),
        .rready  (rready)
    );

    // Serial out: register every output, then XOR them all into one pin.
    localparam int N_OUT = 1 + 1 + 32 + 32 + 1;
    logic [N_OUT-1:0] out_q;
    always_ff @(posedge clk) begin
        out_q <= {io_rd, io_wr, io_addr, io_wdata, bus_error};
        so    <= ^out_q;
    end
endmodule

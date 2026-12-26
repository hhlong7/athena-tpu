// W2: chilliTPU alone, for area and speed after place and route (not a board design).
//
// Four pins. Every input comes from a shift register fed by `si`; every output is
// registered and XORed into `so`, so synthesis cannot delete any logic.
// No register relies on a power-up value: PolarFire flip-flops start unknown.

module fit_tpu (
    input  logic clk,
    input  logic rst_n,
    input  logic si,
    output logic so
);
    // Reset: asserts at once, releases two clock edges after rst_n rises.
    // mt_top's own reset is synchronous and active low.
    logic rst_meta_n, rst_sync_n;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) {rst_sync_n, rst_meta_n} <= 2'b00;
        else        {rst_sync_n, rst_meta_n} <= {rst_meta_n, 1'b1};
    end

    // Serial in: all 65 AXI4-Lite inputs.
    localparam int N_IN = 12 + 1 + 32 + 4 + 1 + 1 + 12 + 1 + 1;
    logic [N_IN-1:0] in_q;
    always_ff @(posedge clk) begin
        if (!rst_sync_n) in_q <= '0;
        else             in_q <= {in_q[N_IN-2:0], si};
    end

    logic [11:0] awaddr, araddr;
    logic        awvalid, wvalid, bready, arvalid, rready;
    logic [31:0] wdata;
    logic [3:0]  wstrb;
    assign {awaddr, awvalid, wdata, wstrb, wvalid, bready, araddr, arvalid, rready} = in_q;

    logic        awready, wready, bvalid, arready, rvalid;
    logic [1:0]  bresp, rresp;
    logic [31:0] rdata;

    mt_top dut (
        .clk           (clk),
        .rst_n         (rst_sync_n),
        .s_axi_awaddr  (awaddr),
        .s_axi_awvalid (awvalid),
        .s_axi_awready (awready),
        .s_axi_wdata   (wdata),
        .s_axi_wstrb   (wstrb),
        .s_axi_wvalid  (wvalid),
        .s_axi_wready  (wready),
        .s_axi_bresp   (bresp),
        .s_axi_bvalid  (bvalid),
        .s_axi_bready  (bready),
        .s_axi_araddr  (araddr),
        .s_axi_arvalid (arvalid),
        .s_axi_arready (arready),
        .s_axi_rdata   (rdata),
        .s_axi_rresp   (rresp),
        .s_axi_rvalid  (rvalid),
        .s_axi_rready  (rready)
    );

    // Serial out: register every output, then XOR them all into one pin.
    localparam int N_OUT = 1 + 1 + 2 + 1 + 1 + 32 + 2 + 1;
    logic [N_OUT-1:0] out_q;
    always_ff @(posedge clk) begin
        out_q <= {awready, wready, bresp, bvalid, arready, rdata, rresp, rvalid};
        so    <= ^out_q;
    end
endmodule

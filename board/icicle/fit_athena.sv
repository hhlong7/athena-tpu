// W1: Athena alone, for area and speed after place and route (not a board design).
//
// Four pins. Every free input comes from a shift register fed by `si`; every
// output is registered and XORed into `so`, so synthesis cannot delete any logic.
// No register relies on a power-up value: PolarFire flip-flops start unknown.

module fit_athena (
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

    // Serial in: the only free input is the 32-bit device read data.
    logic [31:0] in_q;
    always_ff @(posedge clk) begin
        if (!rst_sync_n) in_q <= '0;
        else             in_q <= {in_q[30:0], si};
    end

    logic        iobus_rd, iobus_wr;
    logic [1:0]  iobus_size;
    logic [31:0] iobus_out, iobus_addr;
    logic        xmem_req, xmem_we, xmem_burst;
    logic [31:0] xmem_addr, xmem_wdata;
    logic [3:0]  xmem_wstrb;
    logic [31:0] load_rdata;

    OTTER_MCU #(.XMEM(1'b0)) dut (
        .CLK         (clk),
        .INTR        (1'b0),
        .RESET       (!rst_sync_n),
        .IOBUS_IN    (in_q),
        .IOBUS_READY (1'b1),
        .IOBUS_RD    (iobus_rd),
        .IOBUS_SIZE  (iobus_size),
        .IOBUS_WR    (iobus_wr),
        .IOBUS_OUT   (iobus_out),
        .IOBUS_ADDR  (iobus_addr),
        .XMEM_REQ    (xmem_req),
        .XMEM_WE     (xmem_we),
        .XMEM_BURST  (xmem_burst),
        .XMEM_ADDR   (xmem_addr),
        .XMEM_WDATA  (xmem_wdata),
        .XMEM_WSTRB  (xmem_wstrb),
        .XMEM_READY  (1'b0),
        .XMEM_RVALID (1'b0),
        .XMEM_RDATA  (32'b0),
        .XMEM_IDLE   (1'b1),
        .LOAD_EN     (1'b0),
        .LOAD_WE     (1'b0),
        .LOAD_RE     (1'b0),
        .LOAD_ADDR   (32'b0),
        .LOAD_DATA   (32'b0),
        .LOAD_RDATA  (load_rdata)
    );

    // Serial out: register every output, then XOR them all into one pin.
    localparam int N_OUT = 1 + 2 + 1 + 32 + 32 + 1 + 1 + 1 + 32 + 32 + 4 + 32;
    logic [N_OUT-1:0] out_q;
    always_ff @(posedge clk) begin
        out_q <= {iobus_rd, iobus_size, iobus_wr, iobus_out, iobus_addr,
                  xmem_req, xmem_we, xmem_burst, xmem_addr, xmem_wdata, xmem_wstrb,
                  load_rdata};
        so    <= ^out_q;
    end
endmodule

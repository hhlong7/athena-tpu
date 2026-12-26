`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axi4_master
// Description:
//   Athena's external memory port (XMEM_*) as an AXI4 master, 32-bit data, one
//   transaction at a time.
//
//   Read    one word, or an eight-beat incrementing burst for a cache line.
//           Lines are 32-byte aligned, so a burst never crosses a 4 KB page.
//   Write   one word with byte strobes. The core is released as soon as the
//           write is accepted here; the next request waits for the response,
//           so memory order is kept. idle is high when no write is pending.
//
//   bus_error sets on a response other than OKAY, or a burst whose RLAST is in
//   the wrong place, and stays until reset.
//////////////////////////////////////////////////////////////////////////////////
module axi4_master (
    input  logic clk,
    input  logic rst,

    input  logic        req,
    input  logic        we,
    input  logic        burst,
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    output logic        ready,
    output logic        rvalid,
    output logic [31:0] rdata,
    output logic        idle,
    output logic        bus_error,

    output logic [31:0] m_axi_awaddr,
    output logic [7:0]  m_axi_awlen,
    output logic [2:0]  m_axi_awsize,
    output logic [1:0]  m_axi_awburst,
    output logic        m_axi_awvalid,
    input  logic        m_axi_awready,
    output logic [31:0] m_axi_wdata,
    output logic [3:0]  m_axi_wstrb,
    output logic        m_axi_wlast,
    output logic        m_axi_wvalid,
    input  logic        m_axi_wready,
    input  logic [1:0]  m_axi_bresp,
    input  logic        m_axi_bvalid,
    output logic        m_axi_bready,
    output logic [31:0] m_axi_araddr,
    output logic [7:0]  m_axi_arlen,
    output logic [2:0]  m_axi_arsize,
    output logic [1:0]  m_axi_arburst,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [1:0]  m_axi_rresp,
    input  logic        m_axi_rlast,
    input  logic        m_axi_rvalid,
    output logic        m_axi_rready
);
    typedef enum logic [1:0] { IDLE, READ, WRITE } state_t;
    state_t state;

    logic [31:0] addr_q;
    logic [2:0] left;           // read beats still to come after this one
    logic read_beat;

    assign ready = (state == IDLE);
    assign idle = (state == IDLE);
    assign read_beat = (state == READ) && m_axi_rvalid;
    assign rvalid = read_beat;
    assign rdata = m_axi_rdata;

    assign m_axi_awaddr = addr_q;
    assign m_axi_awlen = 8'd0;
    assign m_axi_awsize = 3'd2;
    assign m_axi_awburst = 2'b01;
    assign m_axi_wlast = 1'b1;
    assign m_axi_bready = (state == WRITE);
    assign m_axi_araddr = addr_q;
    assign m_axi_arsize = 3'd2;
    assign m_axi_arburst = 2'b01;
    assign m_axi_rready = (state == READ);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            m_axi_awvalid <= 1'b0;
            m_axi_wvalid <= 1'b0;
            m_axi_arvalid <= 1'b0;
            bus_error <= 1'b0;
        end else begin
            case (state)
                IDLE: if (req) begin
                    addr_q <= addr;
                    m_axi_wdata <= wdata;
                    m_axi_wstrb <= wstrb;
                    m_axi_arlen <= burst ? 8'd7 : 8'd0;
                    left <= burst ? 3'd7 : 3'd0;
                    m_axi_awvalid <= we;
                    m_axi_wvalid <= we;
                    m_axi_arvalid <= !we;
                    state <= we ? WRITE : READ;
                end
                READ: begin
                    if (m_axi_arready) m_axi_arvalid <= 1'b0;
                    if (read_beat) begin
                        left <= left - 3'd1;
                        if (m_axi_rresp != 2'b00 || m_axi_rlast != (left == 3'd0)) bus_error <= 1'b1;
                        if (left == 3'd0) state <= IDLE;
                    end
                end
                WRITE: begin
                    if (m_axi_awready) m_axi_awvalid <= 1'b0;
                    if (m_axi_wready) m_axi_wvalid <= 1'b0;
                    if (m_axi_bvalid) begin
                        if (m_axi_bresp != 2'b00) bus_error <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

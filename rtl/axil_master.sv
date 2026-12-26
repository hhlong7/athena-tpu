`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axil_master
// Description:
//   Turns Athena's device bus into AXI4-Lite transactions, one at a time.
//
//   Core side: req_rd or req_wr is held, with its address and data, until ready
//   is high for one cycle. Read data is valid in that cycle. A new request may
//   follow in the next cycle.
//
//   A write is finished (ready) only after its AXI response, so a later read
//   cannot reach the device before the write has taken effect.
//
//   Stores of any size become byte strobes. Reads return the whole 32-bit word:
//   the core does not pick bytes out of device words, so software reads words.
//
//   bus_error sets on any response other than OKAY and stays until reset.
//////////////////////////////////////////////////////////////////////////////////
module axil_master #(
    parameter int ADDR_W = 12
) (
    input  logic clk,
    input  logic rst,

    input  logic        req_rd,
    input  logic        req_wr,
    input  logic [ADDR_W-1:0] req_addr,
    input  logic [31:0] req_wdata,      // store data in the low bytes
    input  logic [1:0]  req_size,       // 0 byte, 1 half, 2 word
    output logic        ready,
    output logic [31:0] rdata,
    output logic        bus_error,

    output logic [ADDR_W-1:0] m_axi_awaddr,
    output logic        m_axi_awvalid,
    input  logic        m_axi_awready,
    output logic [31:0] m_axi_wdata,
    output logic [3:0]  m_axi_wstrb,
    output logic        m_axi_wvalid,
    input  logic        m_axi_wready,
    input  logic [1:0]  m_axi_bresp,
    input  logic        m_axi_bvalid,
    output logic        m_axi_bready,
    output logic [ADDR_W-1:0] m_axi_araddr,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [1:0]  m_axi_rresp,
    input  logic        m_axi_rvalid,
    output logic        m_axi_rready
);
    typedef enum logic [1:0] { IDLE, WRITE, READ, DONE } state_t;
    state_t state;

    logic [ADDR_W-1:0] addr_q;
    logic [3:0] size_mask;

    assign size_mask = (req_size == 2'd0) ? 4'b0001 : (req_size == 2'd1) ? 4'b0011 : 4'b1111;

    assign ready = (state == DONE);
    assign m_axi_awaddr = addr_q;
    assign m_axi_araddr = addr_q;
    assign m_axi_bready = (state == WRITE);
    assign m_axi_rready = (state == READ);

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            m_axi_awvalid <= 1'b0;
            m_axi_wvalid <= 1'b0;
            m_axi_arvalid <= 1'b0;
            bus_error <= 1'b0;
        end else begin
            unique case (state)
                IDLE: begin
                    addr_q <= {req_addr[ADDR_W-1:2], 2'b00};
                    m_axi_wdata <= req_wdata << {req_addr[1:0], 3'b000};
                    m_axi_wstrb <= size_mask << req_addr[1:0];
                    if (req_wr) begin
                        m_axi_awvalid <= 1'b1;
                        m_axi_wvalid <= 1'b1;
                        state <= WRITE;
                    end else if (req_rd) begin
                        m_axi_arvalid <= 1'b1;
                        state <= READ;
                    end
                end
                WRITE: begin
                    // The address and the data are accepted separately.
                    if (m_axi_awready) m_axi_awvalid <= 1'b0;
                    if (m_axi_wready) m_axi_wvalid <= 1'b0;
                    if (m_axi_bvalid) begin
                        if (m_axi_bresp != 2'b00) bus_error <= 1'b1;
                        state <= DONE;
                    end
                end
                READ: begin
                    if (m_axi_arready) m_axi_arvalid <= 1'b0;
                    if (m_axi_rvalid) begin
                        rdata <= m_axi_rdata;
                        if (m_axi_rresp != 2'b00) bus_error <= 1'b1;
                        state <= DONE;
                    end
                end
                DONE: state <= IDLE;
            endcase
        end
    end
endmodule

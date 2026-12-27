`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: mem_arb
// Description:
//   Lets two requesters share axi4_master, one transaction at a time.
//     port 0   Athena (or the loader)
//     port 1   tpu_dma
//
//   When both want the memory they take turns. Each port follows Athena's XMEM
//   rules: a request holds until its ready is high, and ready does not depend on
//   that request. A change of turn costs one cycle.
//////////////////////////////////////////////////////////////////////////////////
module mem_arb (
    input  logic clk,
    input  logic rst,

    input  logic [1:0]       req,
    input  logic [1:0]       we,
    input  logic [1:0][2:0]  len,           // words - 1 (reads)
    input  logic [1:0][31:0] addr,
    input  logic [1:0][31:0] wdata,
    input  logic [1:0][3:0]  wstrb,
    output logic [1:0]       ready,
    output logic [1:0]       rvalid,
    output logic [1:0]       idle,          // every accepted write of this port is done

    output logic        m_req,
    output logic        m_we,
    output logic [2:0]  m_len,
    output logic [31:0] m_addr,
    output logic [31:0] m_wdata,
    output logic [3:0]  m_wstrb,
    input  logic        m_ready,
    input  logic        m_rvalid,
    input  logic        m_idle
);
    logic turn;         // port that may send the next request
    logic owner;        // port of the transaction in progress

    assign m_req = req[turn];
    assign m_we = we[turn];
    assign m_len = len[turn];
    assign m_addr = addr[turn];
    assign m_wdata = wdata[turn];
    assign m_wstrb = wstrb[turn];

    always_comb begin
        for (int p = 0; p < 2; p++) begin
            ready[p] = m_ready && turn == 1'(p);
            rvalid[p] = m_rvalid && owner == 1'(p);
            idle[p] = m_idle || owner != 1'(p);
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            turn <= 1'b0;
            owner <= 1'b0;
        end else begin
            if (m_req && m_ready) owner <= turn;
            // Pass the turn on after a request, or when it is not being used.
            if (req[!turn] && (m_ready || !req[turn])) turn <= !turn;
        end
    end
endmodule

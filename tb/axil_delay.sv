`timescale 1ns / 1ps
// Simulation only: puts a random wait on each of the five AXI4-Lite channels
// between the bridge and the TPU (built with +define+SIM_AXI_DELAY). Real
// interconnects add waits like this, and long waits are what expose a cancelled
// device read that is not held.
module stream_delay #(parameter int W = 1, parameter int MAX_WAIT = 12) (
    input  logic clk, input logic rst,
    input  logic in_valid, output logic in_ready, input  logic [W-1:0] in_data,
    output logic out_valid, input logic out_ready, output logic [W-1:0] out_data
);
    logic full;
    int left;
    assign in_ready = !full;
    assign out_valid = full && left == 0;
    always_ff @(posedge clk) begin
        if (rst) full <= 1'b0;
        else if (in_valid && in_ready) begin
            full <= 1'b1;
            out_data <= in_data;
            left <= int'($urandom_range(MAX_WAIT));
        end else if (out_valid && out_ready) full <= 1'b0;
        else if (full && left != 0) left <= left - 1;
    end
endmodule

module axil_delay (
    input  logic clk, input logic rst,
    input  logic [11:0] s_awaddr, input logic s_awvalid, output logic s_awready,
    input  logic [31:0] s_wdata, input logic [3:0] s_wstrb, input logic s_wvalid, output logic s_wready,
    output logic [1:0] s_bresp, output logic s_bvalid, input logic s_bready,
    input  logic [11:0] s_araddr, input logic s_arvalid, output logic s_arready,
    output logic [31:0] s_rdata, output logic [1:0] s_rresp, output logic s_rvalid, input logic s_rready,
    output logic [11:0] m_awaddr, output logic m_awvalid, input logic m_awready,
    output logic [31:0] m_wdata, output logic [3:0] m_wstrb, output logic m_wvalid, input logic m_wready,
    input  logic [1:0] m_bresp, input logic m_bvalid, output logic m_bready,
    output logic [11:0] m_araddr, output logic m_arvalid, input logic m_arready,
    input  logic [31:0] m_rdata, input logic [1:0] m_rresp, input logic m_rvalid, output logic m_rready
);
    stream_delay #(12) AW (clk, rst, s_awvalid, s_awready, s_awaddr, m_awvalid, m_awready, m_awaddr);
    stream_delay #(36) WD (clk, rst, s_wvalid, s_wready, {s_wstrb, s_wdata}, m_wvalid, m_wready, {m_wstrb, m_wdata});
    stream_delay #(2)  BR (clk, rst, m_bvalid, m_bready, m_bresp, s_bvalid, s_bready, s_bresp);
    stream_delay #(12) AR (clk, rst, s_arvalid, s_arready, s_araddr, m_arvalid, m_arready, m_araddr);
    stream_delay #(34) RD (clk, rst, m_rvalid, m_rready, {m_rresp, m_rdata}, s_rvalid, s_rready, {s_rresp, s_rdata});
endmodule

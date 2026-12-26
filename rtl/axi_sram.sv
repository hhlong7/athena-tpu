`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: axi_sram
// Description:
//   On-chip memory with an AXI4 slave port, 32-bit data. It stands where the DDR
//   controller will be, so the system can be built and run without DDR.
//
//   Incrementing bursts of any length, reads and writes, one transaction at a
//   time. A read's first word is valid three cycles after its address is taken,
//   then one word per cycle. Reads win when both arrive together (Athena never
//   sends both).
//
//   An address outside the memory, or a size or burst type other than 4-byte
//   incrementing, gets SLVERR and writes nothing.
//
//   One single-port RAM with byte enables. The word read goes through a second
//   register, because a memory this large spreads over many RAM blocks.
//   BYTES must be a power of two, at least 4096, and BASE a multiple of it.
//////////////////////////////////////////////////////////////////////////////////
module axi_sram #(
    parameter int BYTES = 256 * 1024,
    parameter logic [31:0] BASE = 32'h8000_0000,
    parameter FILE = ""                 // initial contents ($readmemh), or none
) (
    input  logic        clk,
    input  logic        rst,

    input  logic [31:0] awaddr,
    input  logic [7:0]  awlen,
    input  logic [2:0]  awsize,
    input  logic [1:0]  awburst,
    input  logic        awvalid,
    output logic        awready,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    input  logic        wlast,
    input  logic        wvalid,
    output logic        wready,
    output logic [1:0]  bresp,
    output logic        bvalid,
    input  logic        bready,
    input  logic [31:0] araddr,
    input  logic [7:0]  arlen,
    input  logic [2:0]  arsize,
    input  logic [1:0]  arburst,
    input  logic        arvalid,
    output logic        arready,
    output logic [31:0] rdata,
    output logic [1:0]  rresp,
    output logic        rlast,
    output logic        rvalid,
    input  logic        rready
);
    localparam int WORDS = BYTES / 4;
    localparam int AW = $clog2(WORDS);
    localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;

    // Vivado reads ram_style, Synplify reads syn_ramstyle.
    (* ram_style = "block", syn_ramstyle = "lsram" *) logic [31:0] mem [0:WORDS-1];

    generate
        if (FILE != "") begin : g_init
            initial $readmemh(FILE, mem);
        end
    endgenerate

    typedef enum logic [1:0] { IDLE, READ, WRITE, RESP } state_t;
    state_t state;

    logic [AW-1:0] word;            // next word to read or write
    logic bad;                      // this transaction gets SLVERR
    logic [8:0] to_read;            // words not yet requested from the RAM
    logic [31:0] ram_q;             // RAM output register
    logic ram_valid, ram_last;      // ram_q holds a word; it is the last one
    logic advance;                  // the read pipeline moves this cycle
    logic read_ram, write_ram;

    // A burst stays inside one 4 KB page, so its first address decides.
    function automatic logic unsupported(input logic [31:0] addr, input logic [2:0] size, input logic [1:0] kind);
        unsupported = (addr[31:AW+2] != BASE[31:AW+2]) || (size != 3'd2) || (kind != 2'b01);
    endfunction

    assign arready = (state == IDLE);
    assign awready = (state == IDLE) && !arvalid;
    assign wready = (state == WRITE);
    assign bvalid = (state == RESP);
    assign bresp = bad ? SLVERR : OKAY;
    assign rresp = bad ? SLVERR : OKAY;

    assign advance = !rvalid || rready;
    assign read_ram = (state == READ) && (to_read != 9'd0) && advance;
    assign write_ram = (state == WRITE) && wvalid && !bad;

    // No reset here: RAM blocks have none.
    always_ff @(posedge clk) begin
        if (write_ram) begin
            for (int i = 0; i < 4; i++)
                if (wstrb[i]) mem[word][i*8 +: 8] <= wdata[i*8 +: 8];
        end
        if (read_ram) ram_q <= mem[word];
        if (advance) rdata <= ram_q;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            word <= '0;
            bad <= 1'b0;
            to_read <= 9'd0;
            ram_valid <= 1'b0;
            ram_last <= 1'b0;
            rvalid <= 1'b0;
            rlast <= 1'b0;
        end else begin
            if (advance) begin
                ram_valid <= read_ram;
                ram_last <= (to_read == 9'd1);
                rvalid <= ram_valid;
                rlast <= ram_valid && ram_last;
            end

            case (state)
                IDLE: begin
                    if (arvalid) begin
                        word <= araddr[AW+1:2];
                        bad <= unsupported(araddr, arsize, arburst);
                        to_read <= 9'(arlen) + 9'd1;
                        state <= READ;
                    end else if (awvalid) begin
                        word <= awaddr[AW+1:2];
                        bad <= unsupported(awaddr, awsize, awburst);
                        state <= WRITE;
                    end
                end
                READ: begin
                    if (read_ram) begin
                        word <= word + 1'b1;
                        to_read <= to_read - 9'd1;
                    end
                    if (rvalid && rready && rlast) state <= IDLE;
                end
                WRITE: if (wvalid) begin
                    word <= word + 1'b1;
                    if (wlast) state <= RESP;
                end
                RESP: if (bready) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule

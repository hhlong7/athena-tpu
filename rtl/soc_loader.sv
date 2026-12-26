`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: soc_loader
// Description:
//   The serial port of a board: loads a program from a computer, starts it, and
//   then carries what the program prints. scripts/icicle_run.py is the other end.
//
//   After reset the processor is held. Commands, numbers least significant byte
//   first, addresses and lengths in whole words:
//     'H'                        hold the processor; answer 00 'A' 'T' '1' and
//                                CLK_HZ (4 bytes)
//     'W' address count data...  write count words; answer 'w'
//     'C' address count          read count words back; answer 'c' and their
//                                CRC-32 (4 bytes, as zlib computes it)
//     'G'                        let the processor go; no answer
//   A command that stops halfway is dropped after TIMEOUT cycles. While the
//   processor runs, only 'H' is obeyed.
//
//   The program prints through con_*, and ends with exit_wr. The loader then
//   sends 04 and 'P' (pass) or 'F' (fail), which no program prints.
//////////////////////////////////////////////////////////////////////////////////
module soc_loader #(
    parameter int CLK_HZ = 50_000_000,
    parameter int BAUD = 115_200,
    parameter int TIMEOUT = CLK_HZ / 4
) (
    input  logic        clk,
    input  logic        rst,

    input  logic        uart_rx,
    output logic        uart_tx,

    // Memory, one word at a time, only while hold is high
    output logic        hold,
    output logic        load_req,
    output logic        load_we,
    output logic [31:0] load_addr,
    output logic [31:0] load_wdata,
    input  logic        load_ready,
    input  logic        load_rvalid,
    input  logic [31:0] load_rdata,

    // From the running program
    input  logic        con_wr,
    input  logic [7:0]  con_data,
    output logic        con_ready,
    input  logic        exit_wr,
    input  logic        exit_ok,

    output logic        passed,
    output logic        failed
);
    typedef enum logic [2:0] { CMD, ARGS, DATA, STORE, FETCH, FWAIT, CRC, REPLY } state_t;
    state_t state;

    logic [7:0] rx_data, tx_data;
    logic rx_valid, rx_ack, rx_overrun, tx_busy, tx_start;

    uart #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) SERIAL (
        .clk(clk), .rst(rst),
        .tx_start(tx_start), .tx_data(tx_data), .tx_busy(tx_busy), .tx(uart_tx),
        .rx(uart_rx), .rx_data(rx_data), .rx_valid(rx_valid), .rx_overrun(rx_overrun), .rx_ack(rx_ack)
    );

    logic is_write;                     // the command is 'W', not 'C'
    logic [31:0] addr, count, word, crc;
    logic [2:0] index;                  // byte within the arguments or the word
    logic [63:0] reply;                 // sent from the low byte up
    logic [3:0] reply_left;
    logic [31:0] quiet;                 // cycles since the last byte

    // One byte of CRC-32 (reflected, polynomial EDB88320).
    function automatic logic [31:0] crc_byte(input logic [31:0] c, input logic [7:0] b);
        logic [31:0] r;
        r = c ^ {24'b0, b};
        for (int i = 0; i < 8; i++)
            r = r[0] ? ((r >> 1) ^ 32'hEDB8_8320) : (r >> 1);
        crc_byte = r;
    endfunction

    assign rx_ack = rx_valid && (state == CMD || state == ARGS || state == DATA);
    assign load_req = (state == STORE) || (state == FETCH);
    assign load_we = (state == STORE);
    assign load_addr = addr;
    assign load_wdata = word;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= CMD;
            hold <= 1'b1;
            is_write <= 1'b0;
            addr <= '0;
            count <= '0;
            word <= '0;
            crc <= '0;
            index <= '0;
            reply <= '0;
            reply_left <= '0;
            quiet <= '0;
        end else begin
            quiet <= (rx_valid || state == CMD) ? '0 : quiet + 32'd1;

            case (state)
                CMD: if (rx_valid) begin
                    index <= '0;
                    crc <= '1;
                    if (rx_data == "H") begin
                        hold <= 1'b1;
                        reply <= {32'(CLK_HZ), "1", "T", "A", 8'h00};
                        reply_left <= 4'd8;
                        state <= REPLY;
                    end else if (hold && rx_data == "G") begin
                        hold <= 1'b0;
                    end else if (hold && (rx_data == "W" || rx_data == "C")) begin
                        is_write <= (rx_data == "W");
                        state <= ARGS;
                    end
                end

                ARGS: if (rx_valid) begin
                    {count, addr} <= {rx_data, count, addr[31:8]};
                    index <= index + 3'd1;
                    if (index == 3'd7) begin
                        if ({rx_data, count[31:8]} == '0) begin
                            reply <= {24'b0, 32'b0, is_write ? "w" : "c"};
                            reply_left <= is_write ? 4'd1 : 4'd5;
                            state <= REPLY;
                        end else begin
                            state <= is_write ? DATA : FETCH;
                        end
                    end
                end else if (quiet == 32'(TIMEOUT)) begin
                    state <= CMD;
                end

                DATA: if (rx_valid) begin
                    word <= {rx_data, word[31:8]};
                    index <= index + 3'd1;
                    if (index[1:0] == 2'd3) state <= STORE;
                end else if (quiet == 32'(TIMEOUT)) begin
                    state <= CMD;
                end

                STORE: if (load_ready) begin
                    addr <= addr + 32'd4;
                    count <= count - 32'd1;
                    if (count == 32'd1) begin
                        reply <= {56'b0, "w"};
                        reply_left <= 4'd1;
                        state <= REPLY;
                    end else begin
                        state <= DATA;
                    end
                end

                FETCH: if (load_ready) begin
                    count <= count - 32'd1;
                    index <= '0;
                    state <= FWAIT;
                end

                FWAIT: if (load_rvalid) begin
                    addr <= addr + 32'd4;       // load_addr holds until the word is here
                    word <= load_rdata;
                    state <= CRC;
                end

                CRC: begin
                    crc <= crc_byte(crc, word[7:0]);
                    word <= {8'b0, word[31:8]};
                    index <= index + 3'd1;
                    if (index[1:0] == 2'd3) begin
                        if (count == '0) begin
                            reply <= {24'b0, ~crc_byte(crc, word[7:0]), "c"};
                            reply_left <= 4'd5;
                            state <= REPLY;
                        end else begin
                            state <= FETCH;
                        end
                    end
                end

                REPLY: if (reply_left == '0) begin
                    state <= CMD;
                end else if (!tx_busy && !tx_start) begin
                    reply <= {8'b0, reply[63:8]};
                    reply_left <= reply_left - 4'd1;
                end

                default: state <= CMD;
            endcase
        end
    end

    // ---- transmitter: answers while the processor is held, its output while it runs
    logic [1:0] exit_left;              // bytes of the end marker still to send

    assign con_ready = !tx_busy && !tx_start && exit_left == '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            tx_start <= 1'b0;
            tx_data <= '0;
            exit_left <= '0;
            passed <= 1'b0;
            failed <= 1'b0;
        end else begin
            tx_start <= 1'b0;
            if (hold) begin
                exit_left <= '0;
                passed <= 1'b0;
                failed <= 1'b0;
                if (state == REPLY && reply_left != '0 && !tx_busy && !tx_start) begin
                    tx_start <= 1'b1;
                    tx_data <= reply[7:0];
                end
            end else begin
                if (exit_wr && !passed && !failed) begin
                    exit_left <= 2'd2;
                    passed <= exit_ok;
                    failed <= !exit_ok;
                end
                if (con_wr && con_ready) begin
                    tx_start <= 1'b1;
                    tx_data <= con_data;
                end else if (exit_left != '0 && !tx_busy && !tx_start) begin
                    tx_start <= 1'b1;
                    tx_data <= (exit_left == 2'd2) ? 8'h04 : passed ? "P" : "F";
                    exit_left <= exit_left - 2'd1;
                end
            end
        end
    end
endmodule

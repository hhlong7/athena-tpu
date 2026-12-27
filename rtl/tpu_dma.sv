`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: tpu_dma
// Description:
//   Runs a list of chilliTPU jobs from memory while Athena does something else.
//   Athena writes the list, then its address to HEAD; the engine moves the data,
//   starts the array, waits for it and stores the results.
//
//   The list: commands of eight 32-bit words, 32-byte aligned, in external memory.
//   Word 0 bits [3:0] say what a command does.
//     0 END    the job is done
//     1 LOAD   memory to a chilliTPU buffer
//                w0[15:8] memory words per buffer word (3, or 12 for bias)
//                w1 value for BUF_CMD    w2 first buffer address    w3 memory address
//                w4 [15:0] words in a row, [31:16] rows    w5 bytes from row to row
//                w6 [15:0] times to repeat all rows    w7 bytes from repeat to repeat
//              The words, in that order, must fill whole buffer words.
//     2 STORE  chilliTPU's Y buffer to memory, w4 [15:0] buffer words of 12 bytes,
//              one after another; w1, w2, w3 as in LOAD
//     3 WRITE  w0[10:8] registers (1 to 6) from address w1 on, with w2 to w7
//     4 RUN    clear OVF, start the array, wait until it is done
//   Addresses and strides are multiples of 4.
//
//   Registers (word access; reads have no side effects):
//     0x00 HEAD     w   list address; starts the job, ignored while busy
//     0x04 STATUS   r   [0] busy  [1] done  [2] overflow in a RUN  [3] bad command
//     0x08 CONTROL  rw  [0] interrupt when done    w [1] clear done
//     0x0C CYCLES   r   length of the last job
//     0x10 RUN      r   its cycles inside RUN
//     0x14 READS    r   memory words read by the engine since reset
//     0x18 WRITES   r   memory words written by the engine since reset
//     0x1C CPU_READS    r  the same for Athena
//     0x20 CPU_WRITES   r
//     0x24 CPU_WAIT     r  cycles Athena waited while the engine had the memory
//
//   While busy, the engine owns chilliTPU's registers; Athena's accesses to them
//   wait. Before done is set, every result is in memory and Athena's data cache
//   is cleared (inval), so Athena then reads the new results.
//////////////////////////////////////////////////////////////////////////////////
module tpu_dma (
    input  logic clk,
    input  logic rst,

    // Registers
    input  logic        reg_wr,
    input  logic [5:0]  reg_addr,
    input  logic [31:0] reg_wdata,
    output logic [31:0] reg_rdata,
    output logic        busy,
    output logic        irq,

    // Memory (Athena's XMEM rules)
    output logic        mem_req,
    output logic        mem_we,
    output logic [2:0]  mem_len,
    output logic [31:0] mem_addr,
    output logic [31:0] mem_wdata,
    input  logic        mem_ready,
    input  logic        mem_rvalid,
    input  logic [31:0] mem_rdata,
    input  logic        mem_idle,

    output logic        inval,
    input  logic        inval_ready,

    // For the counters: Athena's side of the memory port
    input  logic        cpu_read_word,
    input  logic        cpu_write_word,
    input  logic        cpu_waiting,

    // chilliTPU registers (AXI4-Lite master)
    output logic [11:0] m_axi_awaddr,
    output logic        m_axi_awvalid,
    input  logic        m_axi_awready,
    output logic [31:0] m_axi_wdata,
    output logic        m_axi_wvalid,
    input  logic        m_axi_wready,
    input  logic [1:0]  m_axi_bresp,
    input  logic        m_axi_bvalid,
    output logic [11:0] m_axi_araddr,
    output logic        m_axi_arvalid,
    input  logic        m_axi_arready,
    input  logic [31:0] m_axi_rdata,
    input  logic [1:0]  m_axi_rresp,
    input  logic        m_axi_rvalid,
    output logic        bus_error
);
    import dnn_regs_pkg::*;

    localparam logic [3:0] OP_END = 4'd0, OP_LOAD = 4'd1, OP_STORE = 4'd2, OP_WRITE = 4'd3, OP_RUN = 4'd4;

    typedef enum logic [3:0] {
        IDLE, FETCH, FETCH_WAIT, DECODE,
        LOAD_ADDR, LOAD,
        STORE_ADDR, STORE_CMD, STORE_READ, STORE_WAIT,
        WRITE, RUN_CLEAR, RUN_START, RUN_POLL, RUN_WAIT, FINISH
    } state_t;
    state_t state;

    logic [31:0] head;                  // next command
    logic [31:0] cmd [0:7];
    logic [2:0] fetched;
    logic done, ovf, bad, irq_en;
    logic finish_inval;                 // results are in memory; clearing the cache
    logic [31:0] job_cycles, run_cycles, n_reads, n_writes, n_cpu_reads, n_cpu_writes, n_cpu_wait;

    logic [3:0] op;
    logic [3:0] per_word;
    assign op = cmd[0][3:0];
    assign per_word = cmd[0][11:8];

    // ---- chilliTPU register writes: a new one can start before the last is answered
    logic wr_go, wr_free;
    logic [11:0] wr_addr;
    logic [31:0] wr_data;
    logic [2:0] unanswered;
    logic wr_quiet;                     // every write has been answered

    assign wr_free = (!m_axi_awvalid || m_axi_awready) && (!m_axi_wvalid || m_axi_wready) && unanswered < 3'd6;
    assign wr_quiet = unanswered == 3'd0;

    // ---- LOAD, memory side: read bursts into a FIFO
    logic [31:0] row_addr, rep_addr, src;
    logic [15:0] row_left, rows_left, reps_left;
    logic all_asked;
    logic [2:0] ask_len;
    logic ask;                          // mem_req of the LOAD
    logic [4:0] claimed;                // FIFO places taken, counting words on their way

    logic [31:0] fifo [0:15];
    logic [3:0] fifo_in, fifo_out;
    logic [4:0] fifo_count;
    logic fifo_push, fifo_pop;

    // The next burst: up to 8 words, not past the row or a 4 KB page.
    logic [3:0] burst;
    logic [10:0] to_page;
    always_comb begin
        to_page = 11'd1024 - {1'b0, src[11:2]};
        burst = 4'd8;
        if (row_left < 16'd8) burst = row_left[3:0];
        if (to_page < 11'(burst)) burst = to_page[3:0];
    end

    // ---- LOAD, chilliTPU side
    logic [3:0] lane;                   // next word of the buffer word
    logic lane_cmd;                     // the buffer word is complete: write BUF_CMD

    // ---- STORE
    logic [15:0] items_left;
    logic [31:0] dst;
    logic [1:0] y_lane;
    logic y_valid;                      // y_data waits for the memory
    logic [31:0] y_data;
    logic [2:0] reg_i;

    logic accept, fetch;
    assign accept = mem_req && mem_ready;
    assign fetch = state == FETCH && !y_valid;      // the last result goes first
    assign busy = state != IDLE;
    assign irq = irq_en && done;
    assign inval = finish_inval;

    always_comb begin
        mem_req = fetch || ask || y_valid;
        mem_we = y_valid;
        mem_len = fetch ? 3'd7 : ask_len;
        mem_addr = fetch ? head : y_valid ? dst : src;
        mem_wdata = y_data;
    end

    assign fifo_push = mem_rvalid && state == LOAD;
    assign fifo_pop = state == LOAD && !lane_cmd && fifo_count != 5'd0 && wr_free;

    always_comb begin
        wr_go = 1'b0;
        wr_addr = BUF_CMD_ADDR;
        wr_data = cmd[1];
        unique case (state)
            LOAD_ADDR, STORE_ADDR: begin wr_go = wr_free; wr_addr = BUF_ADDR_ADDR; wr_data = cmd[2]; end
            LOAD: begin
                wr_go = fifo_pop || (lane_cmd && wr_free);
                if (!lane_cmd) begin
                    wr_addr = BUF_DATA0_ADDR + {6'b0, lane, 2'b00};
                    wr_data = fifo[fifo_out];
                end
            end
            STORE_CMD: wr_go = wr_free;
            WRITE: begin wr_go = wr_free; wr_addr = cmd[1][11:0] + {7'b0, reg_i, 2'b00}; wr_data = cmd[3'd2 + reg_i]; end
            RUN_CLEAR: begin wr_go = wr_free; wr_addr = CTRL_ADDR; wr_data = 32'd1 << CTRL_OVF_CLR_LSB; end
            RUN_START: begin wr_go = wr_free; wr_addr = CTRL_ADDR; wr_data = 32'd1 << CTRL_START_LSB; end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (mem_rvalid && state == FETCH_WAIT) cmd[fetched] <= mem_rdata;
        if (fifo_push) fifo[fifo_in] <= mem_rdata;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            {done, ovf, bad, irq_en, finish_inval, bus_error} <= '0;
            {m_axi_awvalid, m_axi_wvalid, m_axi_arvalid} <= '0;
            {ask, all_asked, lane_cmd, y_valid} <= '0;
            {unanswered, fetched, claimed, fifo_in, fifo_out, fifo_count, lane, y_lane, reg_i} <= '0;
            {job_cycles, run_cycles, n_reads, n_writes, n_cpu_reads, n_cpu_writes, n_cpu_wait} <= '0;
        end else begin
            // Registers
            if (reg_wr && reg_addr == 6'h08) begin
                irq_en <= reg_wdata[0];
                if (reg_wdata[1]) done <= 1'b0;
            end

            // chilliTPU write channels
            if (m_axi_awready) m_axi_awvalid <= 1'b0;
            if (m_axi_wready) m_axi_wvalid <= 1'b0;
            if (wr_go) begin
                m_axi_awvalid <= 1'b1;
                m_axi_wvalid <= 1'b1;
                m_axi_awaddr <= wr_addr;
                m_axi_wdata <= wr_data;
            end
            unanswered <= unanswered + 3'(wr_go) - 3'(m_axi_bvalid);
            if (m_axi_arready) m_axi_arvalid <= 1'b0;
            if ((m_axi_bvalid && m_axi_bresp != 2'b00) || (m_axi_rvalid && m_axi_rresp != 2'b00)) bus_error <= 1'b1;

            // FIFO
            if (fifo_push) fifo_in <= fifo_in + 4'd1;
            if (fifo_pop) fifo_out <= fifo_out + 4'd1;
            fifo_count <= fifo_count + 5'(fifo_push) - 5'(fifo_pop);

            // Counters
            if (busy) job_cycles <= job_cycles + 32'd1;
            if (state == RUN_CLEAR || state == RUN_START || state == RUN_POLL || state == RUN_WAIT) run_cycles <= run_cycles + 32'd1;
            if (mem_rvalid) n_reads <= n_reads + 32'd1;
            if (accept && mem_we) n_writes <= n_writes + 32'd1;
            if (cpu_read_word) n_cpu_reads <= n_cpu_reads + 32'd1;
            if (cpu_write_word) n_cpu_writes <= n_cpu_writes + 32'd1;
            if (cpu_waiting) n_cpu_wait <= n_cpu_wait + 32'd1;

            unique case (state)
                IDLE: if (reg_wr && reg_addr == 6'h00) begin
                    head <= {reg_wdata[31:5], 5'b0};
                    {done, ovf, bad} <= '0;
                    job_cycles <= '0;
                    run_cycles <= '0;
                    state <= FETCH;
                end

                FETCH: if (fetch && mem_ready) begin
                    fetched <= 3'd0;
                    head <= head + 32'd32;
                    state <= FETCH_WAIT;
                end
                FETCH_WAIT: if (mem_rvalid) begin
                    fetched <= fetched + 3'd1;
                    if (fetched == 3'd7) state <= DECODE;
                end

                DECODE: begin
                    reg_i <= 3'd0;
                    lane <= 4'd0;
                    lane_cmd <= 1'b0;
                    y_lane <= 2'd0;
                    src <= cmd[3];
                    row_addr <= cmd[3];
                    rep_addr <= cmd[3];
                    dst <= cmd[3];
                    row_left <= cmd[4][15:0];
                    rows_left <= cmd[4][31:16];
                    reps_left <= cmd[6][15:0];
                    items_left <= cmd[4][15:0];
                    all_asked <= 1'b0;
                    unique case (op)
                        OP_END: state <= FINISH;
                        OP_LOAD: state <= (cmd[4][15:0] == 0 || cmd[4][31:16] == 0 || cmd[6][15:0] == 0) ? FETCH : LOAD_ADDR;
                        OP_STORE: state <= (cmd[4][15:0] == 0) ? FETCH : STORE_ADDR;
                        OP_WRITE: state <= WRITE;
                        OP_RUN: state <= RUN_CLEAR;
                        default: begin bad <= 1'b1; state <= FINISH; end
                    endcase
                end

                LOAD_ADDR: if (wr_free) state <= LOAD;
                LOAD: begin
                    // Ask for the next burst when the FIFO has room for all of it.
                    if (!ask && !all_asked && claimed + 5'(burst) <= 5'd16) begin
                        ask <= 1'b1;
                        ask_len <= 3'(burst - 4'd1);
                    end
                    if (ask && mem_ready) begin
                        ask <= 1'b0;
                        if (row_left != 16'(ask_len) + 16'd1) begin
                            src <= src + 32'({ask_len, 2'b00}) + 32'd4;
                            row_left <= row_left - 16'(ask_len) - 16'd1;
                        end else begin
                            row_left <= cmd[4][15:0];
                            if (rows_left != 16'd1) begin
                                rows_left <= rows_left - 16'd1;
                                row_addr <= row_addr + cmd[5];
                                src <= row_addr + cmd[5];
                            end else begin
                                rows_left <= cmd[4][31:16];
                                reps_left <= reps_left - 16'd1;
                                rep_addr <= rep_addr + cmd[7];
                                row_addr <= rep_addr + cmd[7];
                                src <= rep_addr + cmd[7];
                                if (reps_left == 16'd1) all_asked <= 1'b1;
                            end
                        end
                    end
                    claimed <= claimed + ((ask && mem_ready) ? 5'(ask_len) + 5'd1 : 5'd0) - 5'(fifo_pop);

                    if (fifo_pop) begin
                        lane_cmd <= (lane == per_word - 4'd1);
                        lane <= (lane == per_word - 4'd1) ? 4'd0 : lane + 4'd1;
                    end
                    if (lane_cmd && wr_free) lane_cmd <= 1'b0;
                    if (all_asked && claimed == 5'd0 && !lane_cmd) state <= FETCH;
                end

                STORE_ADDR: if (wr_free) state <= STORE_CMD;
                STORE_CMD: if (wr_free) state <= STORE_READ;
                // The answer to FETCH_Y comes when the word is in BUF_DATA.
                STORE_READ: if (wr_quiet && !y_valid) begin
                    m_axi_arvalid <= 1'b1;
                    m_axi_araddr <= BUF_DATA0_ADDR + {8'b0, y_lane, 2'b00};
                    state <= STORE_WAIT;
                end
                STORE_WAIT: if (m_axi_rvalid) begin
                    y_data <= m_axi_rdata;
                    y_valid <= 1'b1;
                    if (y_lane != 2'd2) begin
                        y_lane <= y_lane + 2'd1;
                        state <= STORE_READ;
                    end else begin
                        y_lane <= 2'd0;
                        items_left <= items_left - 16'd1;
                        state <= (items_left == 16'd1) ? FETCH : STORE_CMD;
                    end
                end

                WRITE: if (wr_free) begin
                    reg_i <= reg_i + 3'd1;
                    if (reg_i + 3'd1 >= cmd[0][10:8]) state <= FETCH;
                end

                RUN_CLEAR: if (wr_free) state <= RUN_START;
                RUN_START: if (wr_free) state <= RUN_POLL;
                RUN_POLL: if (wr_quiet) begin
                    m_axi_arvalid <= 1'b1;
                    m_axi_araddr <= STATUS_ADDR;
                    state <= RUN_WAIT;
                end
                RUN_WAIT: if (m_axi_rvalid) begin
                    if (m_axi_rdata[STATUS_DONE_LSB]) begin
                        ovf <= ovf || m_axi_rdata[STATUS_OVF_LSB];
                        state <= FETCH;
                    end else state <= RUN_POLL;
                end

                FINISH: begin
                    if (!finish_inval) finish_inval <= wr_quiet && mem_idle;
                    else if (inval_ready) begin
                        finish_inval <= 1'b0;
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase

            if (y_valid && mem_ready) begin
                y_valid <= 1'b0;
                dst <= dst + 32'd4;
            end
        end
    end

    always_comb begin
        unique case (reg_addr)
            6'h04: reg_rdata = {28'b0, bad, ovf, done, busy};
            6'h08: reg_rdata = {31'b0, irq_en};
            6'h0C: reg_rdata = job_cycles;
            6'h10: reg_rdata = run_cycles;
            6'h14: reg_rdata = n_reads;
            6'h18: reg_rdata = n_writes;
            6'h1C: reg_rdata = n_cpu_reads;
            6'h20: reg_rdata = n_cpu_writes;
            6'h24: reg_rdata = n_cpu_wait;
            default: reg_rdata = 32'b0;
        endcase
    end
endmodule

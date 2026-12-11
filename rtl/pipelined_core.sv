// pipelined_core.sv - 5-stage pipelined RV32I core
//
//   fetch -> decode (+ register file / writeback) -> execute -> memory -> writeback
//
// Hazard handling:
//   * Forwarding into execute from the EX/MEM register (distance 1) and from
//     the writeback result (distance 2); the register file forwards a same-cycle
//     write into decode (distance 3).
//   * Load-use: one-cycle stall of fetch/decode/execute with a bubble into memory.
//   * Control: predict PC+4; branches and jumps resolve in execute. On a
//     mispredict, fetch is redirected and the instruction in decode is flushed
//     (2-cycle penalty).
`ifndef _pipelined_core_sv
`define _pipelined_core_sv

`include "riscv_pkg.sv"

typedef struct packed {
    bool valid;
    riscv::word pc;
} fetch_set_pc_call_t;

typedef struct packed {
    bool _unused_;
} fetch_set_pc_return_t;

typedef struct packed {
    bool advance;
    bool flush;
} stage_signal_t;

typedef struct packed {
    bool valid;
    riscv::instr32 instruction;
    riscv::word pc;
} fetched_instruction_t;


// ----------------------------------------------------------------------------
// Fetch
//
// Requests the instruction at fetch_pc every cycle that decode can take a new
// instruction. Memory answers one cycle later. If decode is stalled when the
// answer arrives, the instruction is held in a one-entry buffer.
// ----------------------------------------------------------------------------
module fetch(
    input logic       clk
    ,input logic      reset
    ,input logic      [`word_address_size-1:0] reset_pc

    // Stage control signalling
    ,input stage_signal_t       fetch_signal_in

    // Control function interfaces
    ,input fetch_set_pc_call_t    fetch_set_pc_call_in
    ,output fetch_set_pc_return_t  fetch_set_pc_return_out

    // Principle operation data path
    ,output memory_io_req           inst_mem_req
    ,input  memory_io_rsp           inst_mem_rsp
    ,output fetched_instruction_t   fetched_instruction_out
    );

import riscv::*;

word    fetch_pc;               // address of the next instruction to request
bool    request_in_flight;      // a request was sent last cycle and is still wanted
bool    held_valid;             // instruction held while decode was stalled
instr32 held_instruction;
word    held_pc;

fetched_instruction_t from_memory;

always_comb begin
    from_memory.valid       = request_in_flight && inst_mem_rsp.valid;
    from_memory.instruction = shuffle_store_data(inst_mem_rsp.data, inst_mem_rsp.addr);
    from_memory.pc          = inst_mem_rsp.addr;

    if (held_valid) begin
        fetched_instruction_out.valid       = true;
        fetched_instruction_out.instruction = held_instruction;
        fetched_instruction_out.pc          = held_pc;
    end else begin
        fetched_instruction_out = from_memory;
    end

    // Ask for the next instruction only if there will be room for it next
    // cycle, and not on a redirect (fetch_pc changes first).
    inst_mem_req          = memory_io_no_req;
    inst_mem_req.addr     = fetch_pc;
    inst_mem_req.do_read  = 4'b1111;
    inst_mem_req.user_tag = 0;
    inst_mem_req.valid    = inst_mem_rsp.ready
                            && !fetch_set_pc_call_in.valid
                            && (fetch_signal_in.advance || !fetched_instruction_out.valid);

    fetch_set_pc_return_out = '0;
end

always_ff @(posedge clk) begin
    if (reset) begin
        fetch_pc          <= reset_pc;
        request_in_flight <= false;
        held_valid        <= false;
    end else begin
        request_in_flight <= inst_mem_req.valid;
        if (inst_mem_req.valid)
            fetch_pc <= fetch_pc + 4;

        if (fetch_set_pc_call_in.valid) begin
            // Redirect: drop anything held or in flight on the wrong path.
            fetch_pc   <= fetch_set_pc_call_in.pc;
            held_valid <= false;
        end else if (!fetch_signal_in.advance) begin
            // Decode is stalled: keep the instruction that arrived this cycle.
            if (!held_valid && from_memory.valid) begin
                held_valid       <= true;
                held_instruction <= from_memory.instruction;
                held_pc          <= from_memory.pc;
            end
        end else begin
            held_valid <= false;   // decode took it
        end
    end
end

endmodule

typedef struct packed {
    bool valid;
    riscv::tag rs1;
    riscv::tag rs2;
    riscv::word rd1;
    riscv::word rd2;
    riscv::word imm;
    riscv::tag wbs;
    bool wbv;
    riscv::funct3 f3;
    riscv::funct7 f7;
    riscv::opcode_q op_q;
    riscv::instr_format format;
    riscv::instr32 instruction;
    riscv::word pc;
} decoded_instruction_t;

typedef struct packed {
    bool valid;
    bool wbv;
    riscv::tag wbs;
    riscv::word wbd;
} writeback_instruction_t;


// ----------------------------------------------------------------------------
// Decode and writeback
//
// Holds the register file. Decode reads it with write-first forwarding, so an
// instruction in writeback this cycle is seen by the instruction in decode.
// When the pipeline is stalled the held instruction re-reads its operands
// every cycle, so a value written back during the stall is not missed.
// ----------------------------------------------------------------------------
module decode_and_writeback (
    input logic       clk
    ,input logic      reset

    // Stage control signalling
    ,input stage_signal_t   decode_signal_in
    ,input stage_signal_t   execute_signal_in
    ,input stage_signal_t   writeback_signal_in

    // Principle operation data path
    ,input fetched_instruction_t fetched_instruction_in
    ,output decoded_instruction_t decoded_instruction_out

    ,input writeback_instruction_t writeback_instruction_in
    );

import riscv::*;

word    reg_file[0:31];

initial begin
    for (int i = 0; i < 32; i++)
        reg_file[i] = `word_size'd0;
end

bool writing;
assign writing = writeback_instruction_in.valid
                 && writeback_instruction_in.wbv
                 && writeback_instruction_in.wbs != 5'd0;

// Register read with write-first forwarding from writeback.
function automatic word read_reg(input tag r);
    if (r == 5'd0)
        return `word_size'd0;
    if (writing && writeback_instruction_in.wbs == r)
        return writeback_instruction_in.wbd;
    return reg_file[r];
endfunction

always_ff @(posedge clk) begin
    tag          rs1;
    tag          rs2;
    tag          rd;
    opcode_q     op_q;
    instr_format format;

    rs1    = decode_rs1(fetched_instruction_in.instruction);
    rs2    = decode_rs2(fetched_instruction_in.instruction);
    rd     = decode_rd(fetched_instruction_in.instruction);
    op_q   = decode_opcode_q(fetched_instruction_in.instruction);
    format = decode_format(op_q);

    if (reset || decode_signal_in.flush) begin
        decoded_instruction_out <= '0;
    end else if (decode_signal_in.advance) begin
        if (fetched_instruction_in.valid) begin
            decoded_instruction_out.valid       <= true;
            decoded_instruction_out.rs1         <= rs1;
            decoded_instruction_out.rs2         <= rs2;
            decoded_instruction_out.rd1         <= read_reg(rs1);
            decoded_instruction_out.rd2         <= read_reg(rs2);
            decoded_instruction_out.wbs         <= rd;
            decoded_instruction_out.wbv         <= decode_writeback(op_q) && rd != 5'd0;
            decoded_instruction_out.f3          <= decode_funct3(fetched_instruction_in.instruction);
            decoded_instruction_out.f7          <= decode_funct7(fetched_instruction_in.instruction, format);
            decoded_instruction_out.op_q        <= op_q;
            decoded_instruction_out.format      <= format;
            decoded_instruction_out.imm         <= decode_imm(fetched_instruction_in.instruction, format);
            decoded_instruction_out.pc          <= fetched_instruction_in.pc;
            decoded_instruction_out.instruction <= fetched_instruction_in.instruction;
        end else begin
            decoded_instruction_out <= '0;          // bubble
        end
    end else begin
        // Stalled: keep the instruction, refresh its operands.
        decoded_instruction_out.rd1 <= read_reg(decoded_instruction_out.rs1);
        decoded_instruction_out.rd2 <= read_reg(decoded_instruction_out.rs2);
    end

    // Write back
    if (!reset && writing)
        reg_file[writeback_instruction_in.wbs] <= writeback_instruction_in.wbd;
end

endmodule


typedef struct packed {
    bool valid;
    riscv::word rd1;
    riscv::word rd2;
    riscv::tag rs1;
    riscv::tag rs2;
    riscv::funct3 f3;
    riscv::opcode_q op_q;
    writeback_instruction_t writeback_instruction;
} executed_instruction_t;

typedef struct packed {
    bool valid;
    riscv::word pc;
    riscv::word exec_result;
    riscv::funct3 f3;
    riscv::opcode_q op_q;
    writeback_instruction_t writeback_instruction;
} memory_instruction_t;

typedef struct packed {
    bool fetch_mispredict;    // redirect fetch to correct_pc
    bool wrong_pc;            // instruction in execute is not on the correct path
    riscv::word correct_pc;
} pc_control_t;


// ----------------------------------------------------------------------------
// Execute
//
// Keeps the architectural PC (the PC the next instruction must have). An
// instruction whose PC does not match is a wrong-path instruction and is
// dropped. Branches and jumps that do not go to PC+4 redirect fetch.
// ----------------------------------------------------------------------------
module execute (
    input logic clk,
    input logic reset,
    input riscv::word reset_pc,

    // Stage control signaling
    input stage_signal_t execute_signal_in,
    input stage_signal_t memory_signal_in,

    // For bypassing
    input executed_instruction_t executed_instruction_in,
    input writeback_instruction_t writeback_instruction_in,

    // Datapath proper
    input decoded_instruction_t decoded_instruction_in,
    output executed_instruction_t executed_instruction_out,

    output pc_control_t pc_control_out
);

import riscv::*;

word        pc;
ext_operand exec_result_comb;
word        next_pc_comb;
word        exec_bypassed_rd1_comb;
word        exec_bypassed_rd2_comb;
bool        on_path;

// Newest value first: EX/MEM (distance 1) before writeback (distance 2).
// A load in EX/MEM has no data yet; control stalls for that case, so the
// address forwarded here is never used.
function automatic word bypass(input tag rs, input word from_regfile);
    if (rs == 5'd0)
        return `word_size'd0;
    if (executed_instruction_in.valid
        && executed_instruction_in.writeback_instruction.wbv
        && executed_instruction_in.writeback_instruction.wbs == rs)
        return executed_instruction_in.writeback_instruction.wbd;
    if (writeback_instruction_in.valid
        && writeback_instruction_in.wbv
        && writeback_instruction_in.wbs == rs)
        return writeback_instruction_in.wbd;
    return from_regfile;
endfunction

always_comb begin
    exec_bypassed_rd1_comb = bypass(decoded_instruction_in.rs1, decoded_instruction_in.rd1);
    exec_bypassed_rd2_comb = bypass(decoded_instruction_in.rs2, decoded_instruction_in.rd2);

    exec_result_comb = execute(
        cast_to_ext_operand(exec_bypassed_rd1_comb),
        cast_to_ext_operand(exec_bypassed_rd2_comb),
        cast_to_ext_operand(decoded_instruction_in.imm),
        decoded_instruction_in.pc,
        decoded_instruction_in.op_q,
        decoded_instruction_in.f3,
        decoded_instruction_in.f7);

    next_pc_comb = compute_next_pc(
        cast_to_ext_operand(exec_bypassed_rd1_comb),
        exec_result_comb,
        decoded_instruction_in.imm,
        decoded_instruction_in.pc,
        decoded_instruction_in.op_q,
        decoded_instruction_in.f3);

    on_path = decoded_instruction_in.valid && decoded_instruction_in.pc == pc;

    pc_control_out = '0;
    if (decoded_instruction_in.valid && !on_path) begin
        // Should not happen after a flush; recover by refetching the right PC.
        pc_control_out.wrong_pc         = true;
        pc_control_out.fetch_mispredict = true;
        pc_control_out.correct_pc       = pc;
    end else if (on_path && next_pc_comb != decoded_instruction_in.pc + 4) begin
        // Taken branch or jump: fetch predicted PC+4.
        pc_control_out.fetch_mispredict = true;
        pc_control_out.correct_pc       = next_pc_comb;
    end
end

always_ff @(posedge clk) begin
    if (reset) begin
        executed_instruction_out <= '0;
        pc <= reset_pc;
    end else if (execute_signal_in.advance && on_path) begin
        pc <= next_pc_comb;

        executed_instruction_out.valid <= true;
        executed_instruction_out.rd1   <= exec_bypassed_rd1_comb;
        executed_instruction_out.rd2   <= exec_bypassed_rd2_comb;
        executed_instruction_out.rs1   <= decoded_instruction_in.rs1;
        executed_instruction_out.rs2   <= decoded_instruction_in.rs2;
        executed_instruction_out.f3    <= decoded_instruction_in.f3;
        executed_instruction_out.op_q  <= decoded_instruction_in.op_q;

        executed_instruction_out.writeback_instruction.valid <= true;
        executed_instruction_out.writeback_instruction.wbs   <= decoded_instruction_in.wbs;
        executed_instruction_out.writeback_instruction.wbv   <= decoded_instruction_in.wbv;
        executed_instruction_out.writeback_instruction.wbd   <= exec_result_comb[`word_size-1:0];
    end else begin
        // Stalled, empty, or wrong-path instruction: send a bubble.
        executed_instruction_out <= '0;
    end
end

endmodule


// ----------------------------------------------------------------------------
// Memory
// ----------------------------------------------------------------------------
module memory (
    input logic       clk
    ,input logic      reset

    // Stage control signalling
    ,input stage_signal_t   memory_signal_in
    ,input stage_signal_t   writeback_signal_in

    // Datapath proper
    ,output memory_io_req   data_mem_req
    ,input  memory_io_rsp   data_mem_rsp
    ,input executed_instruction_t  executed_instruction_in
    ,output memory_instruction_t memory_instruction_out
    );

import riscv::*;

word addr;
assign addr = executed_instruction_in.writeback_instruction.wbd;

always_comb begin
    data_mem_req = memory_io_no_req;

    if (memory_signal_in.advance && executed_instruction_in.valid) begin
        if (executed_instruction_in.op_q == q_store) begin
            data_mem_req.addr     = addr[`word_address_size - 1:0];
            data_mem_req.valid    = true;
            data_mem_req.do_write = shuffle_store_mask(
                memory_mask(cast_to_memory_op(executed_instruction_in.f3)), addr);
            data_mem_req.data     = shuffle_store_data(executed_instruction_in.rd2, addr);
        end else if (executed_instruction_in.op_q == q_load) begin
            data_mem_req.addr     = addr[`word_address_size - 1:0];
            data_mem_req.valid    = true;
            data_mem_req.do_read  = shuffle_store_mask(
                memory_mask(cast_to_memory_op(executed_instruction_in.f3)), addr);
        end
    end
end

always_ff @(posedge clk) begin
    if (reset || !memory_signal_in.advance || !executed_instruction_in.valid) begin
        memory_instruction_out <= '0;
    end else begin
        memory_instruction_out.valid                 <= true;
        memory_instruction_out.exec_result           <= addr;
        memory_instruction_out.f3                    <= executed_instruction_in.f3;
        memory_instruction_out.op_q                  <= executed_instruction_in.op_q;
        memory_instruction_out.writeback_instruction <= executed_instruction_in.writeback_instruction;
    end
end

endmodule


// ----------------------------------------------------------------------------
// Writeback (combinational): picks the load data or the execute result.
// ----------------------------------------------------------------------------
module writeback(
    input stage_signal_t writeback_signal_in
    ,input memory_io_rsp data_mem_rsp
    ,input memory_instruction_t memory_instruction_in
    ,output writeback_instruction_t writeback_instruction_out
    );

import riscv::*;

always_comb begin
    writeback_instruction_out = '0;
    if (writeback_signal_in.advance && memory_instruction_in.valid) begin
        writeback_instruction_out = memory_instruction_in.writeback_instruction;
        if (memory_instruction_in.op_q == q_load) begin
            writeback_instruction_out.wbd = subset_load_data(
                shuffle_load_data(data_mem_rsp.data, memory_instruction_in.exec_result),
                cast_to_memory_op(memory_instruction_in.f3));
        end
    end
end

endmodule


// ----------------------------------------------------------------------------
// Control: stalls and flushes
// ----------------------------------------------------------------------------
module control(
    input pc_control_t pc_control_in,
    input decoded_instruction_t decoded_instruction_in,
    input executed_instruction_t executed_instruction_in,
    output stage_signal_t fetch_signal_out,
    output stage_signal_t decode_signal_out,
    output stage_signal_t execute_signal_out,
    output stage_signal_t memory_signal_out,
    output stage_signal_t writeback_signal_out,
    output fetch_set_pc_call_t fetch_set_pc_call_out
);

import riscv::*;

bool load_use;

always_comb begin
    // A load in memory (EX/MEM) whose result the instruction in execute needs.
    load_use = decoded_instruction_in.valid
               && executed_instruction_in.valid
               && executed_instruction_in.op_q == q_load
               && executed_instruction_in.writeback_instruction.wbv
               && ((decoded_instruction_in.rs1 != 5'd0
                    && executed_instruction_in.writeback_instruction.wbs == decoded_instruction_in.rs1)
                || (decoded_instruction_in.rs2 != 5'd0
                    && executed_instruction_in.writeback_instruction.wbs == decoded_instruction_in.rs2));

    fetch_signal_out      = '{advance: true, flush: false};
    decode_signal_out     = '{advance: true, flush: false};
    execute_signal_out    = '{advance: true, flush: false};
    memory_signal_out     = '{advance: true, flush: false};
    writeback_signal_out  = '{advance: true, flush: false};
    fetch_set_pc_call_out = '0;

    if (load_use) begin
        // Hold fetch, decode and execute for one cycle; execute sends a bubble.
        // (A redirect can't happen now: the instruction in execute isn't executing.)
        fetch_signal_out.advance   = false;
        decode_signal_out.advance  = false;
        execute_signal_out.advance = false;
    end else if (pc_control_in.fetch_mispredict) begin
        // Wrong instructions are in fetch and decode: flush them and refetch.
        fetch_signal_out.flush      = true;
        decode_signal_out.flush     = true;
        fetch_set_pc_call_out.valid = true;
        fetch_set_pc_call_out.pc    = pc_control_in.correct_pc;
    end
end

endmodule


module core #(
    parameter btb_enable = false          // no BTB: static PC+4 prediction
    ) (
    input logic       clk
    ,input logic      reset
    ,input logic      [`word_address_size-1:0] reset_pc
    ,output memory_io_req   inst_mem_req
    ,input  memory_io_rsp   inst_mem_rsp
    ,output memory_io_req   data_mem_req
    ,input  memory_io_rsp   data_mem_rsp);

import riscv::*;

/* verilator lint_off UNOPTFLAT */
stage_signal_t fetch_signal, decode_signal, execute_signal, memory_signal, writeback_signal;
/* verilator lint_on UNOPTFLAT */

fetch_set_pc_call_t     fetch_set_pc_call;
fetch_set_pc_return_t   fetch_set_pc_return;
fetched_instruction_t   fetched_instruction;
decoded_instruction_t   decoded_instruction;
executed_instruction_t  executed_instruction;
memory_instruction_t    memory_instruction;
writeback_instruction_t writeback_instruction;
pc_control_t            pc_control;

fetch fetch_m(.clk(clk), .reset(reset)
    ,.reset_pc(reset_pc)
    ,.fetch_signal_in(fetch_signal)
    ,.fetch_set_pc_call_in(fetch_set_pc_call)
    ,.fetch_set_pc_return_out(fetch_set_pc_return)
    ,.inst_mem_req(inst_mem_req)
    ,.inst_mem_rsp(inst_mem_rsp)
    ,.fetched_instruction_out(fetched_instruction)
    );

decode_and_writeback decode_and_writeback_m(.clk(clk), .reset(reset)
    ,.decode_signal_in(decode_signal)
    ,.execute_signal_in(execute_signal)
    ,.writeback_signal_in(writeback_signal)
    ,.fetched_instruction_in(fetched_instruction)
    ,.decoded_instruction_out(decoded_instruction)
    ,.writeback_instruction_in(writeback_instruction)
    );

execute execute_m(.clk(clk), .reset(reset)
    ,.reset_pc(reset_pc)
    ,.execute_signal_in(execute_signal)
    ,.memory_signal_in(memory_signal)
    ,.executed_instruction_in(executed_instruction)
    ,.writeback_instruction_in(writeback_instruction)
    ,.decoded_instruction_in(decoded_instruction)
    ,.executed_instruction_out(executed_instruction)
    ,.pc_control_out(pc_control)
    );

memory memory_m(.clk(clk), .reset(reset)
    ,.memory_signal_in(memory_signal)
    ,.writeback_signal_in(writeback_signal)
    ,.data_mem_req(data_mem_req)
    ,.data_mem_rsp(data_mem_rsp)
    ,.executed_instruction_in(executed_instruction)
    ,.memory_instruction_out(memory_instruction)
    );

writeback writeback_m(
    .writeback_signal_in(writeback_signal)
    ,.data_mem_rsp(data_mem_rsp)
    ,.memory_instruction_in(memory_instruction)
    ,.writeback_instruction_out(writeback_instruction)
    );

control control_m(
    .pc_control_in(pc_control)
    ,.decoded_instruction_in(decoded_instruction)
    ,.executed_instruction_in(executed_instruction)
    ,.fetch_signal_out(fetch_signal)
    ,.decode_signal_out(decode_signal)
    ,.execute_signal_out(execute_signal)
    ,.memory_signal_out(memory_signal)
    ,.writeback_signal_out(writeback_signal)
    ,.fetch_set_pc_call_out(fetch_set_pc_call)
    );

`ifdef DEBUG_PIPELINE
function automatic string signed_decimal(input logic [31:0] value);
    logic signed [31:0] signed_value;
    signed_value = value;
    return $sformatf("%0d", signed_value);
endfunction

always_ff @(posedge clk) begin
    $display("===== Pipeline Debug Info =====");
    $display("[FETCH]: PC = %h, Instruction = %h, Valid = %b",
             fetched_instruction.pc, fetched_instruction.instruction, fetched_instruction.valid);
    $display("[DECODE]: PC = %h, Instr = %h, rs1 = %d, rs2 = %d, imm = %s",
             decoded_instruction.pc, decoded_instruction.instruction,
             decoded_instruction.rs1, decoded_instruction.rs2, signed_decimal(decoded_instruction.imm));
    $display("[EXECUTE]: OpCode = %s, Result = %s, rd = %d",
             executed_instruction.op_q.name(),
             signed_decimal(executed_instruction.writeback_instruction.wbd),
             executed_instruction.writeback_instruction.wbs);
    if (memory_instruction.valid && memory_instruction.op_q == q_load)
        $display("[MEMORY] (LOAD): Addr = %h, rd = %d",
                 memory_instruction.exec_result, memory_instruction.writeback_instruction.wbs);
    if (data_mem_req.valid && data_mem_req.do_write != 0)
        $display("[MEMORY] (STORE): Addr = %h, Data = %h", data_mem_req.addr, data_mem_req.data);
    if (writeback_instruction.valid && writeback_instruction.wbv)
        $display("[WRITEBACK]: reg[%0d] <= %s", writeback_instruction.wbs, signed_decimal(writeback_instruction.wbd));
end
`endif

endmodule

`endif

// riscv_pkg.sv - RV32I types and helper functions used by the pipelined core.
// Stand-in for the course-provided riscv.sv (not included in this repo).
// Written from the RISC-V unprivileged ISA spec, matching the names and
// call signatures the core uses.
`ifndef _riscv_pkg_sv
`define _riscv_pkg_sv

`include "base.sv"
`include "memory_io.sv"

package riscv;

    typedef logic [31:0] word;
    typedef logic [31:0] instr32;
    typedef logic [4:0]  tag;      // register name
    typedef logic [2:0]  funct3;
    typedef logic [6:0]  funct7;
    typedef logic [31:0] ext_operand;

    typedef enum logic [3:0] {
        q_unknown, q_lui, q_auipc, q_jal, q_jalr, q_branch,
        q_load, q_store, q_op_imm, q_op, q_fence, q_system, q_amo
    } opcode_q;

    typedef enum logic [2:0] {
        r_format, i_format, s_format, b_format, u_format, j_format, x_format
    } instr_format;

    typedef enum logic [2:0] {
        mem_b, mem_h, mem_w, mem_bu, mem_hu, mem_x
    } memory_op;

    // ---------------------------------------------------------------- decode

    function automatic opcode_q decode_opcode_q(input instr32 i);
        case (i[6:0])
            7'b0110111: return q_lui;
            7'b0010111: return q_auipc;
            7'b1101111: return q_jal;
            7'b1100111: return q_jalr;
            7'b1100011: return q_branch;
            7'b0000011: return q_load;
            7'b0100011: return q_store;
            7'b0010011: return q_op_imm;
            7'b0110011: return q_op;
            7'b0001111: return q_fence;
            7'b1110011: return q_system;
            7'b0101111: return q_amo;
            default:    return q_unknown;
        endcase
    endfunction

    function automatic instr_format decode_format(input opcode_q op);
        case (op)
            q_op:                                return r_format;
            q_op_imm, q_load, q_jalr, q_system:  return i_format;
            q_store:                             return s_format;
            q_branch:                            return b_format;
            q_lui, q_auipc:                      return u_format;
            q_jal:                               return j_format;
            default:                             return x_format;
        endcase
    endfunction

    // Source registers are reported as x0 when the format has no such field,
    // so hazard and forwarding logic never matches on immediate bits.
    function automatic tag decode_rs1(input instr32 i);
        case (decode_format(decode_opcode_q(i)))
            r_format, i_format, s_format, b_format: return i[19:15];
            default:                                return 5'd0;
        endcase
    endfunction

    function automatic tag decode_rs2(input instr32 i);
        case (decode_format(decode_opcode_q(i)))
            r_format, s_format, b_format: return i[24:20];
            default:                      return 5'd0;
        endcase
    endfunction

    function automatic tag decode_rd(input instr32 i);
        return i[11:7];
    endfunction

    function automatic funct3 decode_funct3(input instr32 i);
        return i[14:12];
    endfunction

    function automatic funct7 decode_funct7(input instr32 i, input instr_format f);
        // R-type uses funct7; I-type shifts use bit 30 to pick SRAI vs SRLI.
        return (f == r_format || f == i_format) ? i[31:25] : 7'd0;
    endfunction

    function automatic word decode_imm(input instr32 i, input instr_format f);
        case (f)
            i_format: return {{20{i[31]}}, i[31:20]};
            s_format: return {{20{i[31]}}, i[31:25], i[11:7]};
            b_format: return {{19{i[31]}}, i[31], i[7], i[30:25], i[11:8], 1'b0};
            u_format: return {i[31:12], 12'b0};
            j_format: return {{11{i[31]}}, i[31], i[19:12], i[20], i[30:21], 1'b0};
            default:  return 32'd0;
        endcase
    endfunction

    function automatic logic decode_writeback(input opcode_q op);
        case (op)
            q_lui, q_auipc, q_jal, q_jalr, q_load, q_op_imm, q_op: return 1'b1;
            default:                                                return 1'b0;
        endcase
    endfunction

    // --------------------------------------------------------------- execute

    function automatic ext_operand cast_to_ext_operand(input word w);
        return w;
    endfunction

    function automatic word alu(input word a, input word b, input funct3 f3, input logic alt);
        case (f3)
            3'b000: return alt ? a - b : a + b;                       // ADD / SUB
            3'b001: return a << b[4:0];                               // SLL
            3'b010: return ($signed(a) < $signed(b)) ? 32'd1 : 32'd0; // SLT
            3'b011: return (a < b) ? 32'd1 : 32'd0;                   // SLTU
            3'b100: return a ^ b;                                     // XOR
            3'b101: return alt ? word'($signed(a) >>> b[4:0])         // SRA
                               : a >> b[4:0];                         // SRL
            3'b110: return a | b;                                     // OR
            default: return a & b;                                    // AND
        endcase
    endfunction

    function automatic logic branch_taken(input word a, input word b, input funct3 f3);
        case (f3)
            3'b000: return a == b;                    // BEQ
            3'b001: return a != b;                    // BNE
            3'b100: return $signed(a) <  $signed(b);  // BLT
            3'b101: return $signed(a) >= $signed(b);  // BGE
            3'b110: return a <  b;                    // BLTU
            3'b111: return a >= b;                    // BGEU
            default: return 1'b0;
        endcase
    endfunction

    // Result of the instruction (register writeback value, or the memory
    // address for loads/stores, or 1/0 = taken/not taken for branches).
    function automatic ext_operand execute(
        input ext_operand rd1, input ext_operand rd2, input ext_operand imm,
        input word pc, input opcode_q op, input funct3 f3, input funct7 f7);
        case (op)
            q_lui:            return imm;
            q_auipc:          return pc + imm;
            q_jal, q_jalr:    return pc + 4;
            q_branch:         return {31'd0, branch_taken(rd1, rd2, f3)};
            q_load, q_store:  return rd1 + imm;
            // Only SRAI uses bit 30 of an I-type; ADDI etc. must ignore it.
            q_op_imm:         return alu(rd1, imm, f3, (f3 == 3'b101) && f7[5]);
            q_op:             return alu(rd1, rd2, f3, f7[5]);
            default:          return 32'd0;
        endcase
    endfunction

    function automatic word compute_next_pc(
        input ext_operand rd1, input ext_operand exec_result, input word imm,
        input word pc, input opcode_q op, input funct3 f3);
        case (op)
            q_branch: return exec_result[0] ? pc + imm : pc + 4;
            q_jal:    return pc + imm;
            q_jalr:   return (rd1 + imm) & ~32'd1;
            default:  return pc + 4;
        endcase
    endfunction

    // ---------------------------------------------------------------- memory

    function automatic memory_op cast_to_memory_op(input funct3 f3);
        case (f3)
            3'b000: return mem_b;
            3'b001: return mem_h;
            3'b010: return mem_w;
            3'b100: return mem_bu;
            3'b101: return mem_hu;
            default: return mem_x;
        endcase
    endfunction

    function automatic logic [3:0] memory_mask(input memory_op m);
        case (m)
            mem_b, mem_bu: return 4'b0001;
            mem_h, mem_hu: return 4'b0011;
            mem_w:         return 4'b1111;
            default:       return 4'b0000;
        endcase
    endfunction

    // Move byte lanes into position for the low address bits.
    function automatic logic [3:0] shuffle_store_mask(input logic [3:0] mask, input word addr);
        return mask << addr[1:0];
    endfunction

    function automatic word shuffle_store_data(input word data, input word addr);
        return data << (8 * addr[1:0]);
    endfunction

    function automatic word shuffle_load_data(input word data, input word addr);
        return data >> (8 * addr[1:0]);
    endfunction

    // Trim and sign/zero-extend loaded data.
    function automatic word subset_load_data(input word data, input memory_op m);
        case (m)
            mem_b:   return {{24{data[7]}},  data[7:0]};
            mem_bu:  return {24'd0,          data[7:0]};
            mem_h:   return {{16{data[15]}}, data[15:0]};
            mem_hu:  return {16'd0,          data[15:0]};
            default: return data;
        endcase
    endfunction

endpackage

`endif

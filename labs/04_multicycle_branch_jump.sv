`ifndef _core_v
`define _core_v
`include "system.sv"
`include "base.sv"
`include "memory_io.sv"
`include "memory.sv"

// ALU module
module alu (
    input logic [`word_size-1:0] a,
    input logic [`word_size-1:0] b,
    input logic [3:0] alu_control,
    output logic [`word_size-1:0] result
);
    always_comb begin
        case (alu_control)
            4'b0000: result = a + b;
            4'b1000: result = a - b;
            4'b0001: result = a << b[4:0];
            4'b0101: result = a >> b[4:0];
            4'b1101: result = $signed(a) >>> b[4:0];
            4'b0010: result = a | b;
            4'b0011: result = a & b;
            4'b0100: result = a ^ b;
            4'b0110: result = ($signed(a) < $signed(b)) ? 1 : 0;
            4'b0111: result = (a < b) ? 1 : 0;
            default: result = '0;
        endcase
    end
endmodule


// Register file module
module register_file (
    input logic clk,
    input logic rst,
    input logic [4:0] rs1,
    input logic [4:0] rs2,
    input logic [4:0] rd,
    input logic [`word_size-1:0] write_data,
    input logic reg_write_en,
    output logic [`word_size-1:0] read_data1,
    output logic [`word_size-1:0] read_data2
);
    logic [`word_size-1:0] registers [32];

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            for (int i = 0; i < 32; i++) begin
                registers[i] <= '0;
            end
        end else if (reg_write_en && rd != '0) begin
            registers[rd] <= write_data;
        end
    end

    assign read_data1 = (rs1 == '0) ? '0 : registers[rs1];
    assign read_data2 = (rs2 == '0) ? '0 : registers[rs2];
endmodule

module core(
    input logic       clk,
    input logic       reset,
    input logic       [`word_address_size-1:0] reset_pc,
    output memory_io_req   inst_mem_req,
    input  memory_io_rsp   inst_mem_rsp,
    output memory_io_req   data_mem_req,
    input  memory_io_rsp   data_mem_rsp
);

parameter END_PC = 32'h0001007C;

typedef enum {
    stage_fetch,
    stage_decode,
    stage_execute,
    stage_mem,
    stage_writeback
}   stage;

stage   current_stage;

word    pc;
word    instruction;
word    rs1_data, rs2_data, rd_data;
word    alu_result;
logic [3:0] alu_control;
logic reg_write;
logic [4:0] rs1, rs2, rd;
logic [2:0] funct3;
logic [6:0] funct7;
logic [31:0] imm;
logic [3:0] byte_mask;
logic branch_taken;
word branch_target;
word jump_target;

function automatic string signed_decimal(input logic [31:0] value);
    logic signed [31:0] signed_value;
    signed_value = value;
    return $sformatf("%0d", signed_value);
endfunction

alu alu_unit (
    .a(rs1_data),
    .b((instruction[6:0] == 7'b0010011 || instruction[6:0] == 7'b0100011 || instruction[6:0] == 7'b1100011) ? imm : rs2_data),
    .alu_control(alu_control),
    .result(alu_result)
);

register_file reg_file (
    .clk(clk),
    .rst(reset),
    .rs1(rs1),
    .rs2(rs2),
    .rd(rd),
    .write_data(rd_data),
    .reg_write_en(reg_write),
    .read_data1(rs1_data),
    .read_data2(rs2_data)
);

always_comb begin
    case (instruction[6:0])
        7'b0000011: rd_data = data_mem_rsp.data;  // Load instructions
        7'b0010111, 7'b0110111: rd_data = alu_result; // U-type instructions
        7'b1101111, 7'b1100111: rd_data = pc + 4; // JAL, JALR
        default: rd_data = alu_result;
    endcase
end

always_comb begin
    if (current_stage == stage_fetch) begin
        inst_mem_req.addr = pc;
        inst_mem_req.do_read  = 4'b1111;
        inst_mem_req.valid = 1'b1;
    end else begin
        inst_mem_req.addr = '0;
        inst_mem_req.do_read = 4'b0000;
        inst_mem_req.valid = 1'b0;
    end
end

always_ff @(posedge clk) begin
   if (reset)
      pc <= 32'h00010000;
   else if (current_stage == stage_writeback) begin
      if (pc == END_PC) begin
         $display("Reached end of program at PC = %h", pc);
         $finish;
      end else begin
         case (instruction[6:0])
            7'b1100011: pc <= branch_taken ? branch_target : pc + 4; // Branch
            7'b1101111, 7'b1100111: pc <= jump_target; // JAL, JALR
            default: pc <= pc + 4;
         endcase
      end
   end
end

always_ff @(posedge clk) begin
    if (reset)
        current_stage <= stage_fetch;
    else begin
        case (current_stage)
            stage_fetch: begin
                if(inst_mem_rsp.valid) begin
                    current_stage <= stage_decode;
                    instruction <= inst_mem_rsp.data;
                end                              
            end
            stage_decode: begin
                $display("Fetch: PC = %h, Instruction = %h", pc, instruction);
                current_stage <= stage_execute;
                rs1 <= instruction[19:15];
                rs2 <= instruction[24:20];
                rd <= instruction[11:7];
                funct3 <= instruction[14:12];
                funct7 <= instruction[31:25];             
                case (instruction[6:0])
                    7'b0100011: // S-type
                        imm <= {{20{instruction[31]}}, instruction[31:25], instruction[11:7]};
                    7'b0010111, 7'b0110111: // U-type
                        imm <= {instruction[31:12], 12'b0};
                    7'b1100011: // B-type
                        imm <= {{20{instruction[31]}}, instruction[7], instruction[30:25], instruction[11:8], 1'b0};
                    7'b1101111: // JAL
                        imm <= {{12{instruction[31]}}, instruction[19:12], instruction[20], instruction[30:21], 1'b0};                     
                    default: // I-type
                        imm <= {{20{instruction[31]}}, instruction[31:20]};
                endcase
                $display("Decode: Instruction = %h, Opcode = %b", instruction, instruction[6:0]);
            end
            stage_execute: begin
                case (instruction[6:0])
                    7'b0000011: begin // Load instructions (LW, LB)
                        $display("Execute: Load instruction");
                        alu_control <= 4'b0000;
                        reg_write <= 1'b1;
                    end
                    7'b0100011: begin // Store instructions (SW, SB)
                        $display("Execute: Store instruction");
                        alu_control <= 4'b0000;
                        reg_write <= 1'b0;
                    end
                    7'b0110011: begin // R-type
                        $display("Execute: R-type instruction");
                        case (funct3)
                            3'b000: alu_control <= (funct7[5]) ? 4'b1000 : 4'b0000;
                            3'b001: alu_control <= 4'b0001;
                            3'b010: alu_control <= 4'b0110;
                            3'b011: alu_control <= 4'b0111;
                            3'b100: alu_control <= 4'b0100;
                            3'b101: alu_control <= (funct7[5]) ? 4'b1101 : 4'b0101;
                            3'b110: alu_control <= 4'b0010;
                            3'b111: alu_control <= 4'b0011;
                            default: alu_control <= 4'b0000;
                        endcase
                        reg_write <= 1'b1;
                    end
                    7'b0010011: begin // I-type
                        $display("Execute: I-type instruction");
                        case (funct3)
                            3'b000: alu_control <= 4'b0000;
                            3'b001: alu_control <= 4'b0001;
                            3'b010: alu_control <= 4'b0110;
                            3'b011: alu_control <= 4'b0111;
                            3'b100: alu_control <= 4'b0100;
                            3'b101: alu_control <= (funct7[5]) ? 4'b1101 : 4'b0101;
                            3'b110: alu_control <= 4'b0010;
                            3'b111: alu_control <= 4'b0011;
                            default: alu_control <= 4'b0000;
                        endcase
                        reg_write <= 1'b1;
                    end
                    7'b0010111: begin // AUIPC
                        $display("U-type: AUIPC - imm = %s", signed_decimal(imm));
                        alu_control <= 4'b0000;
                        reg_write <= 1'b1;
                    end
                    7'b0110111: begin // LUI
                        $display("U-type: LUI - imm = %s", signed_decimal(imm));
                        alu_control <= 4'b0010;
                        reg_write <= 1'b1;
                    end
                    7'b1100011: begin // Branch instructions
                        $display("Execute: Branch instruction");
                        alu_control <= 4'b1000; // Subtraction for comparison
                        reg_write <= 1'b0;
                        case (funct3)
                            3'b000: branch_taken <= (rs1_data == rs2_data);  // BEQ
                            3'b001: branch_taken <= (rs1_data != rs2_data);  // BNE
                            3'b100: branch_taken <= ($signed(rs1_data) < $signed(rs2_data));  // BLT
                            3'b101: branch_taken <= ($signed(rs1_data) >= $signed(rs2_data)); // BGE
                            3'b110: branch_taken <= (rs1_data < rs2_data);  // BLTU
                            3'b111: branch_taken <= (rs1_data >= rs2_data); // BGEU
                            default: branch_taken <= 1'b0;
                        endcase
                        branch_target <= pc + imm;
                    end
                    7'b1101111: begin // JAL
                        $display("Execute: JAL instruction");
                        alu_control <= 4'b0000; // Addition for PC + 4
                        reg_write <= 1'b1;
                        jump_target <= pc + imm;
                    end
                    7'b1100111: begin // JALR
                        $display("Execute: JALR instruction");
                        alu_control <= 4'b0000; // Addition for base + offset
                        reg_write <= 1'b1;
                        jump_target <= (rs1_data + imm) & 32'hFFFFFFFE;
                    end
                    7'b1110011: begin // ECALL
                        $display("Execute: ECALL instruction");
                        reg_write <= 1'b0;
                        if (rs1_data == 93) begin
                            $display("System exit requested");
                            $finish;
                        end
                    end
                    default: begin
                        $display("Execute: Unknown instruction type, Opcode = %b", instruction[6:0]);
                        reg_write <= 1'b0;
                        alu_control <= 4'b0000;
                    end
                endcase
                current_stage <= stage_mem;
            end
            stage_mem: begin
                case (funct3)
                    3'b000: byte_mask <= 4'b0001 << alu_result[1:0];
                    3'b010: byte_mask <= 4'b1111;
                    default: byte_mask <= 4'b0000;
                endcase
                data_mem_req.do_write <= byte_mask;

                case (instruction[6:0])
                    7'b0000011: begin // Load
                        $display("Memory Stage: Load instruction, Address = %h", alu_result);
                        data_mem_req.addr <= alu_result;
                        data_mem_req.do_read <= 4'b1111;
                        data_mem_req.valid <= 1'b1;
                    end
                    7'b0100011: begin // Store
                        $display("Memory Stage: Store instruction, Address = %h, Data = %s", alu_result, signed_decimal(rs2_data));
                        data_mem_req.addr <= alu_result;
                        data_mem_req.data <= rs2_data;
                        data_mem_req.valid <= 1'b1;
                    end
                endcase
                current_stage <= stage_writeback;
            end
            stage_writeback: begin
                if (reg_write) begin
                    case (instruction[6:0])
                        7'b0000011: $display("Writeback: rd = %0d, value = %s", rd, signed_decimal(data_mem_req.data));
                        7'b1101111, 7'b1100111: $display("Writeback: rd = %0d, value = %h (PC + 4)", rd, pc + 4);
                        default: $display("Writeback: rd = %0d, value = %s", rd, signed_decimal(rd_data));
                    endcase
                end
                current_stage <= stage_fetch;
            end 
        endcase 
    end 
end 

endmodule

`endif
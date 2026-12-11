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


// Pipeline registers
logic [31:0] IF_ID_pc, IF_ID_instruction;
logic [31:0] ID_EX_pc, ID_EX_rs1_data, ID_EX_rs2_data, ID_EX_imm;
logic [4:0]  ID_EX_rs1, ID_EX_rs2, ID_EX_rd;
logic [2:0]  ID_EX_funct3;
logic [6:0]  ID_EX_funct7, ID_EX_opcode;
logic        ID_EX_reg_write;
logic [3:0]  ID_EX_alu_control;

logic [31:0] EX_MEM_alu_result, EX_MEM_rs1_data, EX_MEM_rs2_data, EX_MEM_temp_data;
logic [4:0]  EX_MEM_rd;
logic [2:0]  EX_MEM_funct3;
logic [6:0]  EX_MEM_opcode;
logic        EX_MEM_reg_write;

logic [31:0] MEM_WB_read_data, MEM_WB_alu_result;
logic [4:0]  MEM_WB_rd;
logic [6:0]  MEM_WB_opcode;
logic        MEM_WB_reg_write;


word    pc;
word    alu_result;
logic [3:0] alu_control;
logic [3:0] byte_mask;

function automatic string signed_decimal(input logic [31:0] value);
    logic signed [31:0] signed_value;
    signed_value = value;
    return $sformatf("%0d", signed_value);
endfunction

always_ff @(posedge clk) begin
    if (reset) begin
        inst_mem_req.addr <= '0;
        inst_mem_req.do_read  <= 4'b0000;
        inst_mem_req.valid <= 1'b0;
    end else begin
        inst_mem_req.addr <= pc;
        inst_mem_req.do_read <= 4'b1111;
        inst_mem_req.valid <= 1'b1;
    end
end


register_file reg_file (
    .clk(clk),
    .rst(reset),
    .rs1(IF_ID_instruction[19:15]),
    .rs2(IF_ID_instruction[24:20]),
    .rd(MEM_WB_rd),
    .write_data(MEM_WB_opcode == 7'b0000011 ? MEM_WB_read_data : MEM_WB_alu_result),
    .reg_write_en(MEM_WB_reg_write),
    .read_data1(ID_EX_rs1_data),
    .read_data2(ID_EX_rs2_data)
);


alu alu_unit (
    .a((ID_EX_opcode == 7'b0010011 && ID_EX_funct3 == 3'b000) ? 32'b0 : EX_MEM_rs1_data),
    .b((ID_EX_opcode == 7'b0010011 || ID_EX_opcode == 7'b0100011) ? ID_EX_imm : EX_MEM_rs2_data),
    .alu_control(ID_EX_alu_control),
    .result(alu_result)
);

// Fetch Stage
always_ff @(posedge clk) begin
    if (reset) begin
        pc <= 32'h00010000;
        IF_ID_pc <= 32'h00010000;
        IF_ID_instruction <= 32'b0;
    end else begin
        if (inst_mem_rsp.valid) begin
        pc <= pc + 4;
        IF_ID_pc <= pc;
        IF_ID_instruction <= inst_mem_rsp.data;
        end
    end
end

// Decode Stage
always_ff @(posedge clk) begin
    ID_EX_pc <= IF_ID_pc;
    ID_EX_rs1 <= IF_ID_instruction[19:15];
    ID_EX_rs2 <= IF_ID_instruction[24:20];
    ID_EX_rd <= IF_ID_instruction[11:7];
    ID_EX_funct3 <= IF_ID_instruction[14:12];
    ID_EX_funct7 <= IF_ID_instruction[31:25];
    ID_EX_opcode <= IF_ID_instruction[6:0];
    
    case (IF_ID_instruction[6:0])
        7'b0100011: // S-type
            ID_EX_imm <= {{20{IF_ID_instruction[31]}}, IF_ID_instruction[31:25], IF_ID_instruction[11:7]};
        7'b0010111, 7'b0110111: // U-type
            ID_EX_imm <= {IF_ID_instruction[31:12], 12'b0};
        7'b1101111: // JAL
            ID_EX_imm <= {{12{IF_ID_instruction[31]}}, IF_ID_instruction[19:12], IF_ID_instruction[20], IF_ID_instruction[30:21], 1'b0};
        default: // I-type
            ID_EX_imm <= {{20{IF_ID_instruction[31]}}, IF_ID_instruction[31:20]};
    endcase

    // ALU control logic
    case (IF_ID_instruction[6:0])
        7'b0000011: begin // Load instructions (LW, LB)
            ID_EX_alu_control <= 4'b0000;
            ID_EX_reg_write <= 1'b1;   
        end       
        7'b0100011: begin // Store instructions (SW, SB)
            ID_EX_alu_control <= 4'b0000;
            ID_EX_reg_write <= 1'b0;    
        end    
        7'b0110011: begin // R-type
            case (IF_ID_instruction[14:12])
                3'b000: ID_EX_alu_control <= (IF_ID_instruction[30]) ? 4'b1000 : 4'b0000;
                3'b001: ID_EX_alu_control <= 4'b0001;
                3'b010: ID_EX_alu_control <= 4'b0110;
                3'b011: ID_EX_alu_control <= 4'b0111;
                3'b100: ID_EX_alu_control <= 4'b0100;
                3'b101: ID_EX_alu_control <= (IF_ID_instruction[30]) ? 4'b1101 : 4'b0101;
                3'b110: ID_EX_alu_control <= 4'b0010;
                3'b111: ID_EX_alu_control <= 4'b0011;
                default: ID_EX_alu_control <= 4'b0000;
            endcase
            ID_EX_reg_write <= 1'b1;
        end  
        7'b0010011: begin // I-type
            case (IF_ID_instruction[14:12])
                3'b000: ID_EX_alu_control <= 4'b0000;
                3'b001: ID_EX_alu_control <= 4'b0001;
                3'b010: ID_EX_alu_control <= 4'b0110;
                3'b011: ID_EX_alu_control <= 4'b0111;
                3'b100: ID_EX_alu_control <= 4'b0100;
                3'b101: ID_EX_alu_control <= (IF_ID_instruction[30]) ? 4'b1101 : 4'b0101;
                3'b110: ID_EX_alu_control <= 4'b0010;
                3'b111: ID_EX_alu_control <= 4'b0011;
                default: ID_EX_alu_control <= 4'b0000;
            endcase
            ID_EX_reg_write <= 1'b1;
        end  
        default: begin
            ID_EX_alu_control <= 4'b0000;
            ID_EX_reg_write <= 1'b0;  
        end
    endcase    
end

// Execute Stage
always_ff @(posedge clk) begin 
    if (reset) begin
        EX_MEM_alu_result <= 32'b0;
        EX_MEM_rs1_data <= 32'b0;
        EX_MEM_rs2_data <= 32'b0;
        EX_MEM_rd <= 5'b0;
        EX_MEM_funct3 <= 3'b0;
        EX_MEM_opcode <= 7'b0;
        EX_MEM_reg_write <= 1'b0; 
    end else begin
        EX_MEM_alu_result <= alu_result;
        EX_MEM_rs1_data <= ID_EX_rs1_data;
        EX_MEM_rs2_data <= ID_EX_rs2_data;
        EX_MEM_rd <= ID_EX_rd;
        EX_MEM_funct3 <= ID_EX_funct3;
        EX_MEM_opcode <= ID_EX_opcode;
        EX_MEM_reg_write <= ID_EX_reg_write;
        EX_MEM_temp_data <= EX_MEM_rs2_data;
    end   
end

// Memory Stage
always_ff @(posedge clk) begin
    if (reset) begin
        MEM_WB_alu_result <= 32'b0;
        MEM_WB_rd <= 5'b0;
        MEM_WB_opcode <= 7'b0;
        MEM_WB_reg_write <= 1'b0;
    end else begin
        MEM_WB_alu_result <= EX_MEM_alu_result;
        MEM_WB_rd <= EX_MEM_rd;
        MEM_WB_opcode <= EX_MEM_opcode;
        MEM_WB_reg_write <= EX_MEM_reg_write;

        case (EX_MEM_funct3)
            3'b000: byte_mask <= 4'b0001 << EX_MEM_alu_result[1:0];
            3'b010: byte_mask <= 4'b1111;
            default: byte_mask <= 4'b0000;
        endcase
        data_mem_req.do_write <= byte_mask;

        case (EX_MEM_opcode)
            7'b0000011: begin // Load
                $display("Memory Stage: Load instruction, Address = %h", EX_MEM_alu_result);
                data_mem_req.addr <= EX_MEM_alu_result;
                data_mem_req.do_read <= 4'b1111;
                data_mem_req.valid <= 1'b1;
                MEM_WB_read_data <= data_mem_rsp.data;
            end
            7'b0100011: begin // Store
                $display("Memory Stage: Store instruction, Address = %h, Data = %s", EX_MEM_alu_result, signed_decimal(EX_MEM_temp_data));
                data_mem_req.addr <= EX_MEM_alu_result;
                data_mem_req.data <= EX_MEM_temp_data;
                data_mem_req.valid <= 1'b1;
            end
        endcase 
    end
end


always_ff @(posedge clk) begin
    if (reset) begin
        MEM_WB_read_data <= '0;
        MEM_WB_alu_result <= '0;
        MEM_WB_rd <= '0;
        MEM_WB_opcode <= '0;
        MEM_WB_reg_write <= '0;
    end else begin
        MEM_WB_read_data <= MEM_WB_read_data;
        MEM_WB_alu_result <= EX_MEM_alu_result;
        MEM_WB_rd <= EX_MEM_rd;
        MEM_WB_opcode <= EX_MEM_opcode;
        MEM_WB_reg_write <= EX_MEM_reg_write;

        if (MEM_WB_reg_write) begin
            case (MEM_WB_opcode)
                7'b0000011: $display("Writeback: rd = %d, value = %s", MEM_WB_rd, signed_decimal(MEM_WB_read_data));
                default: $display("Writeback: rd = %d, value = %s", MEM_WB_rd, signed_decimal(MEM_WB_alu_result)); 
            endcase
        end
    end
end




always_ff @(posedge clk) begin
    $display("Pipeline Registers:");
    $display("IF_ID: PC = %h, Instruction = %h", IF_ID_pc, IF_ID_instruction);
    $display("ID_EX: ALU Control = %b, PC = %h, rd = %d, rs1 = %d, rs2 = %d", ID_EX_alu_control, ID_EX_pc, ID_EX_rd, ID_EX_rs1, ID_EX_rs2);
    $display("EX_MEM: ALU Result = %s, rd = %d", signed_decimal(EX_MEM_alu_result), EX_MEM_rd);
    case (MEM_WB_opcode)
            7'b0000011: $display("MEM_WB: Value = %s, rd = %d", signed_decimal(MEM_WB_read_data), MEM_WB_rd); // Load instruction result
            default: $display("MEM_WB: ALU Result = %s, rd = %d", signed_decimal(MEM_WB_alu_result), MEM_WB_rd); // Other instructions
    endcase
end

endmodule

`endif
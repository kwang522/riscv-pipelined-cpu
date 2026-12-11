// Type definitions
typedef logic [4:0] regname_t;
typedef logic [6:0] funct7_t;
typedef logic [2:0] funct3_t;
typedef logic [6:0] opcode_t;
typedef logic [11:0] imm12_t;
typedef logic [19:0] imm20_t;

// Define a struct to hold all parsed instruction fields
typedef struct packed {
    regname_t rd, rs1, rs2;
    funct7_t funct7;
    funct3_t funct3;
    opcode_t opcode;
    imm12_t imm12;
    imm20_t imm20;
} instruction_fields_t;

// Function to convert register number to ABI name
function string reg_to_abi(input regname_t reg_num);
    case(reg_num)
        5'd0: return "zero";
        5'd1: return "ra";
        5'd2: return "sp";
        5'd3: return "gp";
        5'd4: return "tp";
        5'd5: return "t0";
        5'd6: return "t1";
        5'd7: return "t2";
        5'd8: return "s0";
        5'd9: return "s1";
        5'd10: return "a0";
        5'd11: return "a1";
        5'd12: return "a2";
        5'd13: return "a3";
        5'd14: return "a4";
        5'd15: return "a5";
        5'd16: return "a6";
        5'd17: return "a7";
        5'd18: return "s2";
        5'd19: return "s3";
        5'd20: return "s4";
        5'd21: return "s5";
        5'd22: return "s6";
        5'd23: return "s7";
        5'd24: return "s8";
        5'd25: return "s9";
        5'd26: return "s10";
        5'd27: return "s11";
        5'd28: return "t3";
        5'd29: return "t4";
        5'd30: return "t5";
        5'd31: return "t6";
        default: return $sformatf("x%0d", reg_num);
    endcase
endfunction

// Function to parse instruction fields
function instruction_fields_t parse_instruction(input logic [31:0] instruction);
    instruction_fields_t fields;
    fields.opcode = instruction[6:0];
    fields.rd = instruction[11:7];
    fields.funct3 = instruction[14:12];
    fields.rs1 = instruction[19:15];
    fields.rs2 = instruction[24:20];
    fields.funct7 = instruction[31:25];
    fields.imm12 = instruction[31:20];
    fields.imm20 = instruction[31:12];
    return fields;
endfunction

// Main print_instruction function
function void print_instruction(input logic [31:0] pc, input logic [31:0] instruction);
    instruction_fields_t fields;
    logic [31:0] imm;
    string mnemonic;

    fields = parse_instruction(instruction);

    $write("%x: %08x        ", pc, instruction);

    case (fields.opcode)
        7'b0110111: begin // LUI
            imm = {fields.imm20, 12'b0};
            $write("lui     %s,0x%x", reg_to_abi(fields.rd), imm[31:12]);
        end
        7'b0010111: begin // AUIPC
            imm = {fields.imm20, 12'b0};
            $write("auipc   %s,0x%x", reg_to_abi(fields.rd), imm[31:12]);
        end
        7'b1101111: begin // JAL
            imm = {{12{instruction[31]}}, instruction[19:12], instruction[20], instruction[30:21], 1'b0};
            $write("jal     %s,%0d", reg_to_abi(fields.rd), $signed(imm));
        end
        7'b1100111: begin // JALR
            imm = {{20{fields.imm12[11]}}, fields.imm12};
            $write("jalr    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
        end
        7'b1100011: begin // Branch instructions
            imm = {{20{instruction[31]}}, instruction[7], instruction[30:25], instruction[11:8], 1'b0};
            case (fields.funct3)
                3'b000: mnemonic = "beq     ";
                3'b001: mnemonic = "bne     ";
                3'b100: mnemonic = "blt     ";
                3'b101: mnemonic = "bge     ";
                3'b110: mnemonic = "bltu    ";
                3'b111: mnemonic = "bgeu    ";
                default: mnemonic = "unknown ";
            endcase
            $write("%s%s,%s,%0d", mnemonic, reg_to_abi(fields.rs1), reg_to_abi(fields.rs2), $signed(imm));
        end
        7'b0000011: begin // Load instructions
            imm = {{20{fields.imm12[11]}}, fields.imm12};
            case (fields.funct3)
                3'b000: mnemonic = "lb      ";
                3'b001: mnemonic = "lh      ";
                3'b010: mnemonic = "lw      ";
                3'b100: mnemonic = "lbu     ";
                3'b101: mnemonic = "lhu     ";
                default: mnemonic = "unknown ";
            endcase
            $write("%s%s,%0d(%s)", mnemonic, reg_to_abi(fields.rd), $signed(imm), reg_to_abi(fields.rs1));
        end
        7'b0100011: begin // Store instructions
            imm = {{20{instruction[31]}}, instruction[31:25], instruction[11:7]};
            case (fields.funct3)
                3'b000: mnemonic = "sb      ";
                3'b001: mnemonic = "sh      ";
                3'b010: mnemonic = "sw      ";
                default: mnemonic = "unknown ";
            endcase
            $write("%s%s,%0d(%s)", mnemonic, reg_to_abi(fields.rs2), $signed(imm), reg_to_abi(fields.rs1));
        end
        7'b0010011: begin // Immediate arithmetic instructions
            imm = {{20{fields.imm12[11]}}, fields.imm12};
            case (fields.funct3)
                3'b000: $write("addi    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
                3'b010: $write("slti    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
                3'b011: $write("sltiu   %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), imm);
                3'b100: $write("xori    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
                3'b110: $write("ori     %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
                3'b111: $write("andi    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), $signed(imm));
                3'b001: $write("slli    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), imm[4:0]);
                3'b101: begin
                    if (fields.funct7[5]) $write("srai    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), imm[4:0]);
                    else $write("srli    %s,%s,%0d", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), imm[4:0]);
                end
                default: $write("unknown");
            endcase
        end
        7'b0110011: begin // Register arithmetic instructions
            case (fields.funct3)
                3'b000: begin
                    if (fields.funct7[5]) $write("sub     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                    else $write("add     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                end
                3'b001: $write("sll     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                3'b010: $write("slt     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                3'b011: $write("sltu    %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                3'b100: $write("xor     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                3'b101: begin
                    if (fields.funct7[5]) $write("sra     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                    else $write("srl     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                end
                3'b110: $write("or      %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                3'b111: $write("and     %s,%s,%s", reg_to_abi(fields.rd), reg_to_abi(fields.rs1), reg_to_abi(fields.rs2));
                default: $write("unknown");
            endcase
        end
        default: $write("unknown instruction");
    endcase

    $write("\n");
endfunction

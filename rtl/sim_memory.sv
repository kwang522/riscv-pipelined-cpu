// sim_memory.sv - simulation memory with an instruction port and a data port.
// Stand-in for the course-provided memory.sv (not included in this repo).
//
// Both ports share one array. A request accepted on cycle t is answered on
// cycle t+1 (fixed one-cycle latency). Stores use byte-lane write enables.
`ifndef _sim_memory_sv
`define _sim_memory_sv

`include "memory_io.sv"

module dual_port_memory #(
    parameter int unsigned BASE  = 32'h0001_0000,
    parameter int unsigned WORDS = 16384            // 64 KiB
) (
    input  logic         clk,
    input  memory_io_req inst_req,
    output memory_io_rsp inst_rsp,
    input  memory_io_req data_req,
    output memory_io_rsp data_rsp
);

    logic [31:0] mem [0:WORDS-1];

    function automatic int unsigned index(input logic [31:0] addr);
        return (addr - BASE) >> 2;
    endfunction

    function automatic bit in_range(input logic [31:0] addr);
        return addr >= BASE && addr < BASE + WORDS * 4;
    endfunction

    // Registered response fields; ready is always 1.
    logic        inst_valid_q, data_valid_q;
    logic [31:0] inst_addr_q, inst_data_q, data_addr_q, data_data_q;
    logic [1:0]  inst_tag_q, data_tag_q;

    always_comb begin
        inst_rsp.addr = inst_addr_q;  inst_rsp.data = inst_data_q;  inst_rsp.valid = inst_valid_q;
        inst_rsp.ready = 1'b1;         inst_rsp.user_tag = inst_tag_q;
        data_rsp.addr = data_addr_q;  data_rsp.data = data_data_q;  data_rsp.valid = data_valid_q;
        data_rsp.ready = 1'b1;         data_rsp.user_tag = data_tag_q;
    end

    initial begin
        inst_valid_q = 1'b0;
        data_valid_q = 1'b0;
    end

    always_ff @(posedge clk) begin
        // Instruction port (read only)
        inst_valid_q <= inst_req.valid;
        inst_addr_q  <= inst_req.addr;
        inst_tag_q   <= inst_req.user_tag;
        inst_data_q  <= in_range(inst_req.addr) ? mem[index(inst_req.addr)] : 32'h0000_0013; // nop

        // Data port (read-before-write)
        data_valid_q <= data_req.valid;
        data_addr_q  <= data_req.addr;
        data_tag_q   <= data_req.user_tag;
        data_data_q  <= in_range(data_req.addr) ? mem[index(data_req.addr)] : 32'h0;
        if (data_req.valid && in_range(data_req.addr)) begin
            for (int b = 0; b < 4; b++)
                if (data_req.do_write[b])
                    mem[index(data_req.addr)][8*b +: 8] <= data_req.data[8*b +: 8];
        end
    end

endmodule

`endif

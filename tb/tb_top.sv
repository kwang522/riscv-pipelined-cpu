// tb_top.sv - testbench for the pipelined core.
//
// Usage (after building):  +hex=<program.hex> +dump=<out.txt> [+max_cycles=N]
//
// The program is loaded at 0x0001_0000. It ends by storing to TOHOST
// (0x0001_FFF0). The testbench then lets the pipeline drain and writes the
// register file and the data region (0x0001_8000, 256 words) to the dump
// file, plus cycle and instruction counts, for comparison with the
// reference model in tools/iss.py.
`timescale 1ns/1ps

`include "pipelined_core.sv"
`include "sim_memory.sv"

module top;
    localparam logic [31:0] RESET_PC  = 32'h0001_0000;
    localparam logic [31:0] TOHOST    = 32'h0001_FFF0;
    localparam logic [31:0] DATA_BASE = 32'h0001_8000;
    localparam int          DATA_WORDS = 256;

    logic clk = 1'b0;
    logic reset = 1'b1;
    always #5 clk = ~clk;

    memory_io_req inst_req, data_req;
    memory_io_rsp inst_rsp, data_rsp;

    core dut(
        .clk(clk), .reset(reset), .reset_pc(RESET_PC),
        .inst_mem_req(inst_req), .inst_mem_rsp(inst_rsp),
        .data_mem_req(data_req), .data_mem_rsp(data_rsp));

    dual_port_memory #(.BASE(32'h0001_0000), .WORDS(16384)) mem(
        .clk(clk),
        .inst_req(inst_req), .inst_rsp(inst_rsp),
        .data_req(data_req), .data_rsp(data_rsp));

    string hexfile, dumpfile;
    int    max_cycles = 200000;
    int    cycles = 0;
    int    retired = 0;
    int    drain = -1;
    int    tohost_cycle = 0;
    int    fd;

    initial begin
        if (!$value$plusargs("hex=%s", hexfile)) begin
            $display("ERROR: +hex=<file> is required");
            $finish;
        end
        if (!$value$plusargs("dump=%s", dumpfile)) dumpfile = "dump.txt";
        void'($value$plusargs("max_cycles=%d", max_cycles));
        for (int i = 0; i < 16384; i++) mem.mem[i] = 32'h0000_0013;
        $readmemh(hexfile, mem.mem);
        repeat (3) @(posedge clk);
        reset <= 1'b0;
    end

    always @(posedge clk) begin
        if (!reset) begin
            cycles <= cycles + 1;
            if (dut.writeback_instruction.valid) retired <= retired + 1;

            if (drain < 0 && data_req.valid && data_req.do_write != 0 && data_req.addr == TOHOST)
            begin
                drain <= 10;
                tohost_cycle <= cycles;
            end
            else if (drain > 0)
                drain <= drain - 1;
            else if (drain == 0) begin
                fd = $fopen(dumpfile, "w");
                for (int r = 0; r < 32; r++)
                    $fdisplay(fd, "x%0d %08x", r, r == 0 ? 32'h0 : dut.decode_and_writeback_m.reg_file[r]);
                for (int w = 0; w < DATA_WORDS; w++)
                    $fdisplay(fd, "m %08x %08x", DATA_BASE + 4 * w, mem.mem[(DATA_BASE - 32'h0001_0000) / 4 + w]);
                $fdisplay(fd, "cycles %0d", cycles);
                $fdisplay(fd, "retired %0d", retired);
                $fdisplay(fd, "tohost_cycle %0d", tohost_cycle);
                $fclose(fd);
                $finish;
            end

            if (cycles >= max_cycles) begin
                fd = $fopen(dumpfile, "w");
                $fdisplay(fd, "TIMEOUT after %0d cycles", cycles);
                $fclose(fd);
                $finish;
            end
        end
    end
endmodule

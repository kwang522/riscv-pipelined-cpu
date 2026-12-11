// base.sv - basic types and constants shared by the core and testbench.
// Stand-in for the course-provided base.sv (not included in this repo).
`ifndef _base_sv
`define _base_sv

`define word_size 32
`define word_address_size 32

typedef logic bool;
localparam bool true  = 1'b1;
localparam bool false = 1'b0;

`endif

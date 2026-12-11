// memory_io.sv - request/response structs between the core and memory.
// Stand-in for the course-provided memory_io.sv (not included in this repo).
`ifndef _memory_io_sv
`define _memory_io_sv

`include "base.sv"

typedef struct packed {
    logic [`word_address_size-1:0] addr;     // byte address
    logic [`word_size-1:0]         data;     // store data, already shifted into its byte lanes
    logic [3:0]                    do_read;  // byte-lane read enables
    logic [3:0]                    do_write; // byte-lane write enables
    logic                          valid;
    logic [1:0]                    user_tag;
} memory_io_req;

typedef struct packed {
    logic [`word_address_size-1:0] addr;     // address of the request this answers
    logic [`word_size-1:0]         data;     // full aligned word
    logic                          valid;    // response present this cycle
    logic                          ready;    // memory can accept a request this cycle
    logic [1:0]                    user_tag;
} memory_io_rsp;

localparam memory_io_req memory_io_no_req = '0;

`endif

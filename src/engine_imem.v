/*
 * Bit-engine instruction memory (base 0x5800, docs/isa.md section 4).
 *
 * 64 x 16-bit instructions, shared by all engines. Built from flops: small
 * enough that it does not need the SRAM macro, and the engines can read it
 * combinationally (the instruction at PC is available in the same cycle).
 *
 * Bus side: one instruction per 32-bit word, in bits [15:0]; bits [31:16]
 * read 0. The host loads programs here while the engines are halted.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module engine_imem #(
    parameter DEPTH = 64
) (
    input  wire        clk,
    input  wire        rst_n,

    // register bus (slave)
    input  wire        sel,
    input  wire        we,
    input  wire [7:0]  addr,     // byte offset; word index = addr[7:2]
    input  wire [31:0] wdata,
    input  wire [3:0]  wstrb,
    output wire [31:0] rdata,

    // engine read port
    input  wire [5:0]  rd_addr,
    output wire [15:0] rd_data
);

  reg [15:0] mem [0:DEPTH-1];

  wire [5:0] widx = addr[7:2];

  integer i;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (i = 0; i < DEPTH; i = i + 1)
        mem[i] <= 16'd0;  // 0x0000 = "jmp 0": a blank memory just loops at address 0
    end else if (sel && we) begin
      if (wstrb[0]) mem[widx][7:0]  <= wdata[7:0];
      if (wstrb[1]) mem[widx][15:8] <= wdata[15:8];
    end
  end

  assign rdata   = {16'd0, mem[widx]};
  assign rd_data = mem[rd_addr];

  wire _unused = &{addr[1:0], wdata[31:16], wstrb[3:2], 1'b0};

endmodule

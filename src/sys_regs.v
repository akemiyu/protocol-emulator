/*
 * SYS registers (base 0x4000, spec section 5.1).
 *
 *   0x00 ID       RO  chip identifier
 *   0x04 VERSION  RO  architecture version
 *   0x08 CTRL     RW  [0] CPU_RUN  [1] HALT_PINS (1 = release outputs while halted)
 *   0x0C STATUS   RO  [0] MODE (1 = host/halted)
 *   0x10 SCRATCH0 RW  free for host software (and for testing the bus)
 *   0x14 SCRATCH1 RW
 * Anything else in the block reads 0 and ignores writes.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module sys_regs #(
    parameter [31:0] ID      = 32'h5045_4D55,  // "PEMU"
    parameter [31:0] VERSION = 32'h0000_0001
) (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        sel,     // bus request addressed to this block
    input  wire        we,
    input  wire [7:0]  addr,    // byte offset inside the block (only [7:2] decoded)
    input  wire [31:0] wdata,
    input  wire [3:0]  wstrb,
    output reg  [31:0] rdata,

    input  wire        mode,
    output wire        cpu_run,
    output wire        halt_pins
);

  reg [1:0]  ctrl;
  reg [31:0] scratch0, scratch1;

  assign cpu_run   = ctrl[0];
  assign halt_pins = ctrl[1];

  // Apply byte enables to a register's old value
  function [31:0] merge(input [31:0] old, input [31:0] new_v, input [3:0] strb);
    integer i;
    begin
      for (i = 0; i < 4; i = i + 1)
        merge[i*8 +: 8] = strb[i] ? new_v[i*8 +: 8] : old[i*8 +: 8];
    end
  endfunction

  // Register number = byte offset / 4. addr[1:0] (byte inside the register)
  // is ignored: wstrb says which bytes are written (spec section 5 bus rules).
  wire [5:0] reg_idx = addr[7:2];
  wire       wr      = sel && we;
  wire [1:0] _unused = addr[1:0];

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctrl     <= 2'b00;
      scratch0 <= 32'd0;
      scratch1 <= 32'd0;
    end else if (wr) begin
      case (reg_idx)
        6'h02: if (wstrb[0]) ctrl <= wdata[1:0];
        6'h04: scratch0 <= merge(scratch0, wdata, wstrb);
        6'h05: scratch1 <= merge(scratch1, wdata, wstrb);
        default: ;
      endcase
    end
  end

  always @* begin
    case (reg_idx)
      6'h00:   rdata = ID;
      6'h01:   rdata = VERSION;
      6'h02:   rdata = {30'd0, ctrl};
      6'h03:   rdata = {31'd0, mode};
      6'h04:   rdata = scratch0;
      6'h05:   rdata = scratch1;
      default: rdata = 32'd0;
    endcase
  end

endmodule

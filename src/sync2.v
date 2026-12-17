/*
 * 2-flop synchronizer.
 *
 * Pins change at any time, not just on our clock edge. A flop that samples a
 * signal mid-change can go metastable (neither 0 nor 1 for a while). A second
 * flop gives it a full clock period to settle before any logic sees it.
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module sync2 #(
    parameter WIDTH = 1,
    parameter [WIDTH-1:0] RESET_VALUE = {WIDTH{1'b0}}
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire [WIDTH-1:0] d,
    output wire [WIDTH-1:0] q
);

  reg [WIDTH-1:0] s1, s2;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s1 <= RESET_VALUE;
      s2 <= RESET_VALUE;
    end else begin
      s1 <= d;
      s2 <= s1;
    end
  end

  assign q = s2;

endmodule

`default_nettype none
`timescale 1ns / 1ps

module sync2 #(
    parameter int WIDTH = 1,
    parameter logic[WIDTH-1:0] RESET_VALUE = 0
) (
    input logic clk,
    input logic rst_n,
    input logic[WIDTH-1:0] d,
    output logic[WIDTH-1:0] q
);

logic [WIDTH-1:0] ff1;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ff1 <= RESET_VALUE;
        q <= RESET_VALUE;
    end else begin
        ff1 <= d;
        q <= ff1;
    end
end
    
endmodule
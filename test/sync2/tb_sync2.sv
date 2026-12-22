`default_nettype none
`timescale 1ns / 1ps

module tb_sync2();

initial begin
    $dumpfile("tb_sync2.fst");
    $dumpvars(0, tb_sync2);
    #1;
end

logic clk;
logic rst_n;
logic d_a;
logic q_a;
logic [2:0] d_b;
logic [2:0] q_b;

sync2 #(
    .WIDTH(1)
) u_a (
    .clk(clk),
    .rst_n(rst_n),
    .d(d_a),
    .q(q_a)
);

sync2 #(
    .WIDTH(3),
    .RESET_VALUE(3'b100)
) u_b (
    .clk(clk),
    .rst_n(rst_n),
    .d(d_b),
    .q(q_b)
);
    
endmodule
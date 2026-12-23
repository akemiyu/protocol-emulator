`default_nettype none
`timescale 1ns / 1ps

module tb_spi_target();

initial begin
    $dumpfile("tb_spi_target.vcd");
    $dumpvars(0, tb_spi_target);
    #1;
end

logic clk;
logic rst_n;

logic spi_sck;
logic spi_mosi;
logic spi_miso;
logic spi_csn;

logic[7:0] rx_byte;
logic rx_valid;
logic[7:0] tx_byte;

spi_target u_spi_target (
    .clk(clk),
    .rst_n(rst_n),
    .spi_sck(spi_sck),
    .spi_mosi(spi_mosi),
    .spi_miso(spi_miso),
    .spi_csn(spi_csn),
    .rx_byte(rx_byte),
    .rx_valid(rx_valid),
    .tx_byte(tx_byte)
);

endmodule
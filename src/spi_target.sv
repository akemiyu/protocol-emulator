`default_nettype none
`timescale 1ns / 1ps

module spi_target (
    input logic clk,
    input logic rst_n,

    // pin facing
    input logic spi_sck,
    input logic spi_mosi,
    output logic spi_miso,
    input logic spi_csn,
    
    // handler facing
    output logic[7:0] rx_byte,
    output logic rx_valid,
    input logic[7:0] tx_byte
);

logic sck_s, mosi_s, csn_s;

// sck, mosi, cs_n in mode 0
sync2 #(
    .WIDTH(3),
    .RESET_VALUE(3'b001)
) u_spi (
    .clk(clk),
    .rst_n(rst_n),
    .d({spi_sck, spi_mosi, spi_csn}),
    .q({sck_s, mosi_s, csn_s})
);

logic sck_s_prev, csn_s_prev;
logic sck_rise, sck_fall, csn_fall;

assign sck_rise = sck_s && ~sck_s_prev && ~csn_s; // sample on sck rise
assign sck_fall = ~sck_s && sck_s_prev && ~csn_s; // shift out on sck fall
assign csn_fall = ~csn_s && csn_s_prev; // reload tx on cs fall in case of bit 7 loss due to incorrect sck rst & shift out before sample

logic[2:0] bit_cnt;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        sck_s_prev <= 1'b0;
        csn_s_prev <= 1'b1;
        rx_byte <= 8'h00;
        rx_valid <= 1'b0;
        bit_cnt <= 3'b000;
    end else begin
        sck_s_prev <= sck_s;
        csn_s_prev <= csn_s;

        if (sck_rise) begin
            bit_cnt <= bit_cnt + 1'b1;
            rx_byte <= {rx_byte[6:0], mosi_s};
            rx_valid <= bit_cnt == 3'b111;
        end else begin
            rx_valid <= 1'b0;
        end

        if (csn_s) begin
            bit_cnt <= 3'b000;
        end
    end
end

endmodule
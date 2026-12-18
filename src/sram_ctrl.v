/*
 * SRAM bus slave: 4 KB (1024 x 32) IHP SRAM macro at 0x0000-0x0FFF.
 *
 * Every macro input comes from a flop (as the IHP example requires), so an
 * access takes 3 cycles:
 *   IDLE: a request arrives (sel) -> capture address, data, byte mask
 *   ACC : macro inputs are stable; the macro samples them on this cycle's edge
 *   DONE: macro output is valid -> ready = 1, rdata = macro output
 * The master holds its request until ready (spec section 5), so it has
 * already dropped it by the time this block is back in IDLE.
 *
 * Byte enables map straight onto the macro's bit mask: wstrb[k] enables
 * bits [8k+7:8k].
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module sram_ctrl (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        sel,     // bus request addressed to the SRAM
    input  wire        we,
    input  wire [11:0] addr,    // byte address inside the SRAM (only [11:2] used)
    input  wire [31:0] wdata,
    input  wire [3:0]  wstrb,
    output wire        ready,
    output wire [31:0] rdata
);

  localparam ST_IDLE = 2'd0;
  localparam ST_ACC  = 2'd1;
  localparam ST_DONE = 2'd2;

  reg [1:0]  state;
  reg        m_men, m_wen, m_ren;
  reg [9:0]  m_addr;
  reg [31:0] m_din, m_bm;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state  <= ST_IDLE;
      m_men  <= 1'b0;
      m_wen  <= 1'b0;
      m_ren  <= 1'b0;
      m_addr <= 10'd0;
      m_din  <= 32'd0;
      m_bm   <= 32'd0;
    end else begin
      case (state)
        ST_IDLE: if (sel) begin
          m_men  <= 1'b1;
          m_wen  <= we;
          m_ren  <= !we;
          m_addr <= addr[11:2];
          m_din  <= wdata;
          m_bm   <= {{8{wstrb[3]}}, {8{wstrb[2]}}, {8{wstrb[1]}}, {8{wstrb[0]}}};
          state  <= ST_ACC;
        end
        ST_ACC: begin
          m_men <= 1'b0;  // macro only enabled for the one cycle it samples
          m_wen <= 1'b0;
          m_ren <= 1'b0;
          state <= ST_DONE;
        end
        default: state <= ST_IDLE;  // ST_DONE: ready is high this cycle
      endcase
    end
  end

  assign ready = (state == ST_DONE);

  wire [31:0] dout;

  // The instance name ("sram") is referenced by MACROS and
  // PDN_MACRO_CONNECTIONS in src/config.json (as "u_sram.sram" after flattening).
  RM_IHPSG13_1P_1024x32_c2_bm_bist sram (
      .A_CLK      (clk),
      .A_MEN      (m_men),
      .A_WEN      (m_wen),
      .A_REN      (m_ren),
      .A_ADDR     (m_addr),
      .A_DIN      (m_din),
      .A_DLY      (1'b1),  // must be tied high (macro datasheet)
      .A_DOUT     (dout),
      .A_BM       (m_bm),
      .A_BIST_CLK (1'b0),
      .A_BIST_EN  (1'b0),
      .A_BIST_MEN (1'b0),
      .A_BIST_WEN (1'b0),
      .A_BIST_REN (1'b0),
      .A_BIST_ADDR(10'd0),
      .A_BIST_DIN (32'd0),
      .A_BIST_BM  (32'd0)
  );

  assign rdata = dout;

  wire _unused = &{addr[1:0], 1'b0};

endmodule

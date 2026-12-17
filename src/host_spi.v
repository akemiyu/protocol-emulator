/*
 * Host port: SPI target (mode 0, MSB first) that masters the register bus.
 *
 * Commands (spec section 7):
 *   02 AH AL D0 D1 D2 D3 ...     WRITE words, address auto-increments by 4
 *   03 AH AL xx  -> D0 D1 D2 D3  READ words (xx = dummy byte), auto-increment
 *   9F           -> I0 I1 I2 I3  ID (does not touch the bus)
 * Words are big-endian on the wire.
 *
 * SCK is not used as a clock. It is synchronized into clk and its edges are
 * detected, so the whole chip stays on one clock (spec rule 1). Cost: SCK must
 * be much slower than clk (see spec section 7 for the limit).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module host_spi (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,     // MODE pin, synchronized: port only active in host mode
    input  wire        sck_i,      // raw pins
    input  wire        mosi_i,
    input  wire        csn_i,
    output reg         miso,
    input  wire [31:0] id_value,   // returned by 9F

    // register bus master
    output reg         bus_valid,
    output reg         bus_we,
    output reg  [15:0] bus_addr,
    output reg  [31:0] bus_wdata,
    output wire [3:0]  bus_wstrb,
    input  wire        bus_ready,
    input  wire [31:0] bus_rdata
);

  localparam CMD_WRITE = 8'h02;
  localparam CMD_READ  = 8'h03;
  localparam CMD_ID    = 8'h9F;

  // Byte phases of a transaction
  localparam PH_CMD   = 3'd0;
  localparam PH_AH    = 3'd1;
  localparam PH_AL    = 3'd2;
  localparam PH_DUMMY = 3'd3;
  localparam PH_DATA  = 3'd4;
  localparam PH_IGN   = 3'd5;  // unknown command: ignore until CS rises

  assign bus_wstrb = 4'hF;  // host always writes whole words

  // ---------------------------------------------------------------- pins in
  wire sck_s, mosi_s, csn_s;
  sync2 #(.WIDTH(3), .RESET_VALUE(3'b100)) u_sync (
      .clk(clk), .rst_n(rst_n),
      .d({csn_i, sck_i, mosi_i}),
      .q({csn_s, sck_s, mosi_s})
  );

  reg sck_q;  // previous SCK, for edge detection
  always @(posedge clk or negedge rst_n)
    if (!rst_n) sck_q <= 1'b0;
    else        sck_q <= sck_s;

  wire selected = enable && !csn_s;
  wire sck_rise = selected &&  sck_s && !sck_q;
  wire sck_fall = selected && !sck_s &&  sck_q;

  // ---------------------------------------------------------------- state
  reg [2:0]  phase;
  reg [7:0]  cmd;
  reg [2:0]  bit_cnt;     // bits received in the current byte
  reg [6:0]  rx_sr;       // first 7 bits of the current byte
  reg [1:0]  wbyte;       // write: bytes collected in the current word
  reg [23:0] wbuf;        // write: first 3 bytes of the current word
  reg        tx_on;       // shifting data out on MISO
  reg [4:0]  tx_cnt;      // bits sent in the current word
  reg [31:0] tx_sr;       // word being shifted out
  reg [31:0] rbuf;        // next word to send (prefetched)

  wire       byte_done = sck_rise && (bit_cnt == 3'd7);
  wire [7:0] rx_byte   = {rx_sr, mosi_s};

  // Bus requests are raised here and held until the bus answers.
  // Successive requests are hundreds of clocks apart, so a new one never
  // arrives while one is still outstanding.
  reg        req;
  reg        req_we;
  reg [31:0] req_wdata;

  always @* begin
    req       = 1'b0;
    req_we    = 1'b0;
    req_wdata = {wbuf, rx_byte};
    if (byte_done && phase == PH_AL && cmd == CMD_READ) req = 1'b1;          // first word
    if (byte_done && phase == PH_DATA && cmd == CMD_WRITE && wbyte == 2'd3) begin
      req    = 1'b1;
      req_we = 1'b1;
    end
    if (sck_fall && tx_on && tx_cnt == 5'd0 && cmd == CMD_READ) req = 1'b1;  // prefetch next
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      phase     <= PH_CMD;
      cmd       <= 8'h00;
      bit_cnt   <= 3'd0;
      rx_sr     <= 7'd0;
      wbyte     <= 2'd0;
      wbuf      <= 24'd0;
      tx_on     <= 1'b0;
      tx_cnt    <= 5'd0;
      tx_sr     <= 32'd0;
      rbuf      <= 32'd0;
      miso      <= 1'b0;
      bus_valid <= 1'b0;
      bus_we    <= 1'b0;
      bus_addr  <= 16'd0;
      bus_wdata <= 32'd0;
    end else begin
      // ---- bus handshake (runs even after CS rises, so a request always finishes)
      if (bus_valid && bus_ready) begin
        bus_valid <= 1'b0;
        if (!bus_we) rbuf <= bus_rdata;
        bus_addr <= bus_addr + 16'd4;
      end
      if (req) begin
        bus_valid <= 1'b1;
        bus_we    <= req_we;
        bus_wdata <= req_wdata;
      end

      if (!selected) begin
        // CS high (or host mode off): get ready for the next command
        phase   <= PH_CMD;
        bit_cnt <= 3'd0;
        wbyte   <= 2'd0;
        tx_on   <= 1'b0;
        tx_cnt  <= 5'd0;
        miso    <= 1'b0;
      end else begin
        // ---- receive: sample MOSI on SCK rising edge
        if (sck_rise) begin
          rx_sr   <= rx_byte[6:0];
          bit_cnt <= bit_cnt + 3'd1;
        end

        if (byte_done) begin
          case (phase)
            PH_CMD: begin
              cmd <= rx_byte;
              case (rx_byte)
                CMD_WRITE, CMD_READ: phase <= PH_AH;
                CMD_ID: begin
                  rbuf  <= id_value;
                  tx_on <= 1'b1;
                  phase <= PH_DATA;
                end
                default: phase <= PH_IGN;
              endcase
            end
            PH_AH: begin
              bus_addr[15:8] <= rx_byte;
              phase          <= PH_AL;
            end
            PH_AL: begin
              bus_addr[7:0] <= rx_byte;
              phase         <= (cmd == CMD_READ) ? PH_DUMMY : PH_DATA;
            end
            PH_DUMMY: begin
              tx_on <= 1'b1;  // first data bit goes out on the next falling edge
              phase <= PH_DATA;
            end
            PH_DATA: begin
              if (cmd == CMD_WRITE) begin
                wbuf  <= {wbuf[15:0], rx_byte};
                wbyte <= wbyte + 2'd1;
              end
            end
            default: ;
          endcase
        end

        // ---- transmit: change MISO on SCK falling edge (host samples on rising)
        if (sck_fall && tx_on) begin
          if (tx_cnt == 5'd0) begin
            miso  <= rbuf[31];
            tx_sr <= {rbuf[30:0], 1'b0};
          end else begin
            miso  <= tx_sr[31];
            tx_sr <= {tx_sr[30:0], 1'b0};
          end
          tx_cnt <= tx_cnt + 5'd1;
        end
      end
    end
  end

endmodule

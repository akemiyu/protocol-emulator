/*
 * Protocol emulator: top level.
 *
 * Week 1 skeleton: reset synchronizer, MODE pin, host port (SPI), register
 * bus decoder, SYS registers. See docs/spec.md section 3 (pins), section 5 (bus), section 7 (host).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module tt_um_akemiyu (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // ------------------------------------------------------------ reset
  // Async assert, sync deassert (spec rule 2): reset starts immediately,
  // but ends on a clock edge so no flop sees it release mid-cycle.
  reg [1:0] rst_sync;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) rst_sync <= 2'b00;
    else        rst_sync <= {rst_sync[0], 1'b1};
  wire rst_n_s = rst_sync[1];

  // ------------------------------------------------------------ MODE pin
  wire mode;  // 1 = host mode (halted), 0 = run mode
  sync2 #(.WIDTH(1), .RESET_VALUE(1'b1)) u_mode_sync (
      .clk(clk), .rst_n(rst_n_s), .d(ui_in[7]), .q(mode)
  );

  // ------------------------------------------------------------ register bus
  wire        bus_valid, bus_we, bus_ready;
  wire [15:0] bus_addr;
  wire [31:0] bus_wdata, bus_rdata;
  wire [3:0]  bus_wstrb;

  localparam [31:0] CHIP_ID = 32'h5045_4D55;  // "PEMU"

  // ------------------------------------------------------------ host port
  wire host_miso;
  host_spi u_host (
      .clk(clk), .rst_n(rst_n_s),
      .enable(mode),
      .sck_i(ui_in[0]), .mosi_i(ui_in[1]), .csn_i(ui_in[2]),
      .miso(host_miso),
      .id_value(CHIP_ID),
      .bus_valid(bus_valid), .bus_we(bus_we), .bus_addr(bus_addr),
      .bus_wdata(bus_wdata), .bus_wstrb(bus_wstrb),
      .bus_ready(bus_ready), .bus_rdata(bus_rdata)
  );

  // ------------------------------------------------------------ address decoder
  // Each block owns a 256-byte window chosen by addr[15:8] (spec section 5.1).
  // SRAM: 4 KB at 0x0000-0x0FFF (0x1000-0x3FFF reserved for a larger macro).
  wire sel_sram = bus_valid && (bus_addr[15:12] == 4'h0);
  wire sel_sys  = bus_valid && (bus_addr[15:8] == 8'h40);

  wire [31:0] sys_rdata, sram_rdata;
  wire        sram_ready;

  // Registers answer in the same cycle; the SRAM takes 3 cycles.
  assign bus_ready = sel_sram ? sram_ready : bus_valid;
  assign bus_rdata = sel_sram ? sram_rdata :
                     sel_sys  ? sys_rdata  : 32'hDEAD_BEEF;

  // ------------------------------------------------------------ SRAM
  sram_ctrl u_sram (
      .clk(clk), .rst_n(rst_n_s),
      .sel(sel_sram), .we(bus_we), .addr(bus_addr[11:0]),
      .wdata(bus_wdata), .wstrb(bus_wstrb),
      .ready(sram_ready), .rdata(sram_rdata)
  );

  // ------------------------------------------------------------ SYS registers
  wire cpu_run, halt_pins;
  sys_regs #(.ID(CHIP_ID)) u_sys (
      .clk(clk), .rst_n(rst_n_s),
      .sel(sel_sys), .we(bus_we), .addr(bus_addr[7:0]),
      .wdata(bus_wdata), .wstrb(bus_wstrb), .rdata(sys_rdata),
      .mode(mode), .cpu_run(cpu_run), .halt_pins(halt_pins)
  );

  // ------------------------------------------------------------ pins
  // Host mode: MISO on uo_out[0]. Run-mode pins come with the pin layer.
  assign uo_out  = {7'd0, mode ? host_miso : 1'b0};
  assign uio_out = 8'd0;
  assign uio_oe  = 8'd0;

  wire _unused = &{ena, ui_in[6:3], uio_in, cpu_run, halt_pins, 1'b0};

endmodule

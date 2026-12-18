/*
 * Bit engine (docs/isa.md). Step 1: the core.
 *
 *   Implemented: PC, fetch from instruction memory, SET (pins, x, y, oe),
 *                JMP (all conditions except !osre), delay [n], wrap,
 *                EN / RESTART / ORIGIN, halt (MODE pin), register readback.
 *   Not yet:     WAIT, IN, OUT, PUSH/PULL, MOV, IRQ (they run as NOPs:
 *                1 cycle + delay), side-set, FIFOs, event vectors, NCO.
 *
 * Timing model (isa.md section 2): every instruction takes 1 engine cycle
 * plus its delay. An engine cycle is a clk edge where `tick` is high (tick
 * comes from an NCO later; tied to 1 for now = every clk).
 *
 * Instruction format: [15:13] op, [12:9] delay (no side-set yet), [8:0] args.
 *
 * Per-engine registers (offset inside the engine's 0x40 window):
 *   0x00 CTRL      [0] EN, [1] RESTART (write 1: PC <- ORIGIN, clears delay)
 *   0x08 EXECCTRL  [5:0] WRAP_BOTTOM, [13:8] WRAP_TOP, [19:16] JMP_PIN
 *   0x10 PINCTRL   [18:16] SET_BASE, [22:20] SET_COUNT (0-5)
 *   0x14 ORIGIN    [5:0]
 *   0x2C STATUS    RO: [5:0] PC, [11:8] delay left, [31:16] current instruction
 *   0x30 X         read; write only while EN = 0
 *   0x34 Y         read; write only while EN = 0
 * Other offsets read 0 (filled in by later steps).
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

module bit_engine (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        halt,      // 1 = host mode: freeze (state is kept)
    input  wire        tick,      // engine cycle enable

    // register bus (slave), this engine's 0x40-byte window
    input  wire        sel,
    input  wire        we,
    input  wire [5:0]  addr,
    input  wire [31:0] wdata,
    input  wire [3:0]  wstrb,
    output reg  [31:0] rdata,

    // instruction memory read port
    output wire [5:0]  pc_o,
    input  wire [15:0] instr,

    // signals from / to the crossbar
    input  wire [15:0] in_pins,
    output reg  [7:0]  out_val,
    output reg  [7:0]  out_oe
);

  // ---------------------------------------------------------------- opcodes
  localparam OP_JMP  = 3'b000;
  localparam OP_WAIT = 3'b001;
  localparam OP_IN   = 3'b010;
  localparam OP_OUT  = 3'b011;
  localparam OP_PUSH = 3'b100;  // PUSH / PULL
  localparam OP_MOV  = 3'b101;
  localparam OP_IRQ  = 3'b110;
  localparam OP_SET  = 3'b111;

  // ---------------------------------------------------------------- config registers
  reg        en;
  reg [5:0]  wrap_bottom, wrap_top;
  reg [3:0]  jmp_pin;
  reg [2:0]  set_base, set_count;
  reg [5:0]  origin;

  // ---------------------------------------------------------------- execution state
  reg [5:0]  pc;
  reg [3:0]  delay_cnt;
  reg [31:0] x, y;

  assign pc_o = pc;

  // ---------------------------------------------------------------- decode
  wire [2:0] op     = instr[15:13];
  wire [3:0] delay  = instr[12:9];
  wire [2:0] cond   = instr[8:6];   // JMP condition, also SET / MOV destination
  wire [5:0] target = instr[5:0];   // JMP address
  wire [4:0] value  = instr[4:0];   // SET value

  // An engine cycle with the engine enabled and not halted
  wire run   = en && tick && !halt;
  // ... that executes an instruction (no delay left to burn)
  wire exec  = run && (delay_cnt == 4'd0);

  // Next PC without a jump: wrap from WRAP_TOP back to WRAP_BOTTOM (free, no cycle)
  wire [5:0] pc_seq = (pc == wrap_top) ? wrap_bottom : pc + 6'd1;

  reg jmp_take;
  always @* begin
    case (cond)
      3'd0:    jmp_take = 1'b1;              // always
      3'd1:    jmp_take = (x == 32'd0);      // !x
      3'd2:    jmp_take = (x != 32'd0);      // x--
      3'd3:    jmp_take = (y == 32'd0);      // !y
      3'd4:    jmp_take = (y != 32'd0);      // y--
      3'd5:    jmp_take = (x != y);          // x!=y
      3'd6:    jmp_take = in_pins[jmp_pin];  // pin
      default: jmp_take = 1'b0;              // !osre: needs the OSR (step 3)
    endcase
  end

  // SET pins / oe: SET_COUNT bits of `value`, written to outputs starting at
  // SET_BASE (wrapping around 8 outputs).
  function [7:0] rotl8(input [7:0] v, input [2:0] n);
    rotl8 = (v << n) | (v >> (4'd8 - {1'b0, n}));
  endfunction

  wire [7:0] set_mask = rotl8((8'd1 << set_count) - 8'd1, set_base);
  wire [7:0] set_bits = rotl8({3'd0, value}, set_base);

  // Byte-enable merge (spec section 5 bus rules)
  function [31:0] merge(input [31:0] old, input [31:0] new_v, input [3:0] strb);
    integer i;
    begin
      for (i = 0; i < 4; i = i + 1)
        merge[i*8 +: 8] = strb[i] ? new_v[i*8 +: 8] : old[i*8 +: 8];
    end
  endfunction

  wire [3:0]  reg_idx = addr[5:2];
  wire        wr      = sel && we;
  wire [31:0] execctrl = {12'd0, jmp_pin, 2'd0, wrap_top, 2'd0, wrap_bottom};
  wire [31:0] pinctrl  = {9'd0, set_count, 1'b0, set_base, 16'd0};
  wire [31:0] execctrl_w = merge(execctrl, wdata, wstrb);
  wire [31:0] pinctrl_w  = merge(pinctrl, wdata, wstrb);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      en          <= 1'b0;
      wrap_bottom <= 6'd0;
      wrap_top    <= 6'd63;  // default: run through all of memory, then wrap to 0
      jmp_pin     <= 4'd0;
      set_base    <= 3'd0;
      set_count   <= 3'd0;
      origin      <= 6'd0;
      pc          <= 6'd0;
      delay_cnt   <= 4'd0;
      x           <= 32'd0;
      y           <= 32'd0;
      out_val     <= 8'd0;
      out_oe      <= 8'd0;
    end else begin
      // ---- execute
      if (run && delay_cnt != 4'd0) begin
        delay_cnt <= delay_cnt - 4'd1;
      end
      if (exec) begin
        delay_cnt <= delay;
        pc        <= pc_seq;
        case (op)
          OP_JMP: begin
            if (jmp_take) pc <= target;
            if (cond == 3'd2) x <= x - 32'd1;  // x-- decrements whether or not it jumps
            if (cond == 3'd4) y <= y - 32'd1;
          end
          OP_SET: begin
            case (cond)
              3'd0: out_val <= (out_val & ~set_mask) | (set_bits & set_mask);
              3'd1: x       <= {27'd0, value};
              3'd2: y       <= {27'd0, value};
              3'd3: out_oe  <= (out_oe  & ~set_mask) | (set_bits & set_mask);
              default: ;
            endcase
          end
          default: ;  // OP_WAIT, OP_IN, OP_OUT, OP_PUSH, OP_MOV, OP_IRQ: later steps
        endcase
      end

      // ---- register writes (after execute, so the bus wins on the same cycle)
      if (wr) begin
        case (reg_idx)
          4'h0: if (wstrb[0]) begin
            en <= wdata[0];
            if (wdata[1]) begin  // RESTART
              pc        <= origin;
              delay_cnt <= 4'd0;
            end
          end
          4'h2: begin
            wrap_bottom <= execctrl_w[5:0];
            wrap_top    <= execctrl_w[13:8];
            jmp_pin     <= execctrl_w[19:16];
          end
          4'h4: begin
            set_base  <= pinctrl_w[18:16];
            set_count <= (pinctrl_w[22:20] > 3'd5) ? 3'd5 : pinctrl_w[22:20];
          end
          4'h5: if (wstrb[0]) origin <= wdata[5:0];
          4'hC: if (!en) x <= merge(x, wdata, wstrb);
          4'hD: if (!en) y <= merge(y, wdata, wstrb);
          default: ;
        endcase
      end
    end
  end

  // ---------------------------------------------------------------- register reads
  always @* begin
    case (reg_idx)
      4'h0:    rdata = {31'd0, en};
      4'h2:    rdata = execctrl;
      4'h4:    rdata = pinctrl;
      4'h5:    rdata = {26'd0, origin};
      4'hB:    rdata = {instr, 4'd0, delay_cnt, 2'd0, pc};
      4'hC:    rdata = x;
      4'hD:    rdata = y;
      default: rdata = 32'd0;
    endcase
  end

  wire _unused = &{OP_WAIT, OP_IN, OP_OUT, OP_PUSH, OP_MOV, OP_IRQ, 1'b0};

endmodule

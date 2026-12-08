`timescale 1ns/1ps

module whisper_core #(
  parameter int QUANT_BITS  = 8,
  parameter int WEIGHT_MODE = 1  // 0: ROM-baked, 1: writable weight SRAM
)(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        cfg_we,
  input  logic [3:0]  cfg_addr,
  input  logic signed [7:0] cfg_wdata,
  input  logic        pcm_we,
  input  logic [3:0]  pcm_addr,
  input  logic signed [7:0] pcm_wdata,
  input  logic        start_i,
  output logic        busy_o,
  output logic        done_o,
  output logic        out_valid_o,
  output logic [1:0]  out_tok_o,
  output logic signed [7:0] out_logit_o,
  output logic [1:0]  best_tok_o
);
  logic signed [7:0] pcm_mem [0:15];
  logic signed [7:0] wgt_mem [0:15];

  function automatic logic signed [7:0] rom_weight(input logic [3:0] idx);
    case (idx)
      4'd0:  return 8'sd4; 4'd2:  return 8'sd1;
      4'd5:  return 8'sd4; 4'd7:  return 8'sd1;
      4'd8:  return 8'sd1; 4'd10: return 8'sd4;
      4'd13: return 8'sd1; 4'd15: return 8'sd4;
      default: return 8'sd0;
    endcase
  endfunction

  function automatic logic signed [7:0] q_weight(input logic signed [7:0] raw);
    if (QUANT_BITS == 4) begin
      if (raw > 8'sd7) return 8'sd7;
      else if (raw < -8'sd8) return -8'sd8;
      else return raw;
    end else return raw;
  endfunction

  always_ff @(posedge clk) begin
    if (pcm_we) pcm_mem[pcm_addr] <= pcm_wdata;
    if (WEIGHT_MODE == 1 && cfg_we) wgt_mem[cfg_addr] <= cfg_wdata;
  end

  typedef enum logic [1:0] { S_IDLE, S_MEL, S_GEMM, S_DONE } state_t;
  state_t st;
  logic signed [7:0] mel [0:3];
  logic [1:0] band, tok;
  logic signed [7:0] best_val;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st <= S_IDLE;
      band <= 2'd0; tok <= 2'd0;
      busy_o <= 1'b0; done_o <= 1'b0;
      out_valid_o <= 1'b0; out_tok_o <= 2'd0; out_logit_o <= 8'sd0;
      best_tok_o <= 2'd0; best_val <= -8'sd128;
      for (int i = 0; i < 4; i++) mel[i] <= 8'sd0;
    end else begin
      out_valid_o <= 1'b0;
      case (st)
        S_IDLE: begin
          done_o <= 1'b0;
          if (start_i) begin
            busy_o <= 1'b1;
            band <= 2'd0;
            tok <= 2'd0;
            best_val <= -8'sd128;
            best_tok_o <= 2'd0;
            st <= S_MEL;
          end
        end
        S_MEL: begin
          logic signed [15:0] abs_sum;
          logic signed [15:0] shifted_mel;
          abs_sum = 16'sd0;
          for (int k = 0; k < 4; k++) begin
            logic signed [7:0] s;
            s = pcm_mem[{band, k[1:0]}];
            abs_sum = abs_sum + ((s < 0) ? -16'(s) : 16'(s));
          end
          shifted_mel = abs_sum >>> 2;
          mel[band] <= (shifted_mel > 16'sd127) ? 8'sd127 : shifted_mel[7:0];
          if (band == 2'd3) st <= S_GEMM;
          else band <= band + 2'd1;
        end
        S_GEMM: begin
          logic signed [23:0] acc;
          logic signed [23:0] sh;
          logic signed [7:0] lg;
          acc = 24'sd0;
          for (int j = 0; j < 4; j++) begin
            logic signed [7:0] w;
            w = q_weight((WEIGHT_MODE == 0) ? rom_weight({tok, j[1:0]}) : wgt_mem[{tok, j[1:0]}]);
            acc = acc + (24'(mel[j]) * 24'(w));
          end
          sh = acc >>> 2;
          if (sh <= 24'sd0) lg = 8'sd0;
          else if (sh > 24'sd127) lg = 8'sd127;
          else lg = sh[7:0];
          out_valid_o <= 1'b1;
          out_tok_o <= tok;
          out_logit_o <= lg;
          if (lg > best_val) begin
            best_val <= lg;
            best_tok_o <= tok;
          end
          if (tok == 2'd3) st <= S_DONE;
          else tok <= tok + 2'd1;
        end
        S_DONE: begin
          busy_o <= 1'b0;
          done_o <= 1'b1;
          st <= S_IDLE;
        end
        default: st <= S_IDLE;
      endcase
    end
  end
endmodule

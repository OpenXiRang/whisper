`timescale 1ns/1ps
module whisper_tb;
  parameter int QUANT_BITS  = 8;
  parameter int WEIGHT_MODE = 1;

  logic clk = 0;
  logic rst_n = 0;
  logic cfg_we = 0;
  logic [3:0] cfg_addr = 0;
  logic signed [7:0] cfg_wdata = 0;
  logic pcm_we = 0;
  logic [3:0] pcm_addr = 0;
  logic signed [7:0] pcm_wdata = 0;
  logic start_i = 0;
  logic busy_o, done_o, out_valid_o;
  logic [1:0] out_tok_o, best_tok_o;
  logic signed [7:0] out_logit_o;

  always #5 clk <= ~clk;

  whisper_core #(.QUANT_BITS(QUANT_BITS), .WEIGHT_MODE(WEIGHT_MODE)) dut (.*);

  logic [7:0] pcm_vec [0:63];
  logic [7:0] wgt_vec [0:15];
  logic [7:0] gld_vec [0:15];
  int errors = 0;

  initial begin
    $readmemh("pcm.hex", pcm_vec);
    $readmemh("weights.hex", wgt_vec);
    $readmemh("golden.hex", gld_vec);

    if (WEIGHT_MODE == 1) begin
      for (int i = 0; i < 16; i++) begin
        @(negedge clk);
        cfg_we = 1; cfg_addr = i[3:0]; cfg_wdata = signed'(wgt_vec[i]);
        @(posedge clk);
      end
      cfg_we = 0;
    end

    @(negedge clk);
    rst_n = 1;

    for (int fr = 0; fr < 4; fr++) begin
      for (int s = 0; s < 16; s++) begin
        @(negedge clk);
        pcm_we = 1; pcm_addr = s[3:0]; pcm_wdata = signed'(pcm_vec[fr * 16 + s]);
        @(posedge clk);
      end
      pcm_we = 0;
      @(negedge clk); start_i = 1;
      @(posedge clk);
      @(negedge clk); start_i = 0;

      for (int cyc = 0; cyc < 100; cyc++) begin
        @(posedge clk);
        if (out_valid_o) begin
          if (out_logit_o !== signed'(gld_vec[fr * 4 + int'(out_tok_o)])) errors++;
        end
        if (done_o && !busy_o) break;
      end
      if (best_tok_o !== fr[1:0]) errors++;
    end

    if (errors !== 0) begin
      $display("FAIL whisper bits=%0d wmode=%0d errors=%0d", QUANT_BITS, WEIGHT_MODE, errors);
      $finish(1);
    end
    $display("PASS whisper: bits=%0d wmode=%0d 4-frame Chinese Log-Mel+GEMM verified", QUANT_BITS, WEIGHT_MODE);
    $finish(0);
  end
endmodule

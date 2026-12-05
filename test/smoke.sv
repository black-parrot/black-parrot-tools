// Small SystemVerilog design for tool smoke tests: packages, packed structs,
// parameters, generate loops, always_ff/always_comb and a self-checking bench.

package smoke_pkg;
  typedef struct packed {
    logic [3:0] hi;
    logic [3:0] lo;
  } pair_s;

  function automatic logic [7:0] swap(pair_s p);
    return {p.lo, p.hi};
  endfunction
endpackage

module smoke_counter
  import smoke_pkg::*;
 #(parameter int width_p = 8)
  (input  logic               clk_i
  ,input  logic               reset_i
  ,input  logic               en_i
  ,output logic [width_p-1:0] count_o
  ,output logic [width_p-1:0] parity_o
  );

  always_ff @(posedge clk_i)
    if (reset_i)   count_o <= '0;
    else if (en_i) count_o <= count_o + 1'b1;

  for (genvar i = 0; i < width_p; i++) begin : g
    assign parity_o[i] = ^count_o[i:0];
  end
endmodule

module smoke_top
  import smoke_pkg::*;
  (input  logic       clk_i
  ,input  logic       reset_i
  ,output logic [7:0] swapped_o
  ,output logic [7:0] parity_o
  );

  logic [7:0] count;
  smoke_counter #(.width_p(8)) counter
    (.clk_i(clk_i), .reset_i(reset_i), .en_i(1'b1), .count_o(count), .parity_o(parity_o));

  pair_s pair;
  always_comb begin
    pair = count;
    swapped_o = swap(pair);
  end
endmodule

module smoke_tb;
  logic clk = 1'b0, reset = 1'b1;
  logic [7:0] swapped, parity;

  smoke_top dut (.clk_i(clk), .reset_i(reset), .swapped_o(swapped), .parity_o(parity));

  always #5 clk = ~clk;

  initial begin
    @(negedge clk) reset = 1'b0;
    repeat (18) @(negedge clk);
    // count == 8'h12 after 18 enabled cycles
    if (swapped !== 8'h21) begin
      $display("FAIL: swapped=%h", swapped);
      $fatal(1);
    end
    $display("PASS");
    $finish;
  end
endmodule

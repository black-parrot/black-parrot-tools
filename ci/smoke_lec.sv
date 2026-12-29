// Three versions of one saturating counter for the equivalence checkers'
// smoke tests: the original, a refactor that behaves the same (REFACTORED),
// and one with a bug (BROKEN: wraps instead of saturating).
module smoke_lec
 #(parameter width_p = 4)
  (input                      clk_i
   , input                    reset_i
   , input                    up_i
   , input                    down_i
   , output logic [width_p-1:0] count_o
   , output logic             full_o
   );

  logic [width_p-1:0] count_r;

`ifdef REFACTORED
  logic [width_p-1:0] count_n;
  always_comb
    unique case ({up_i, down_i})
      2'b10  : count_n = (&count_r) ? count_r : count_r + 1'b1;
      2'b01  : count_n = (|count_r) ? count_r - 1'b1 : '0;
      default: count_n = count_r;
    endcase

  always_ff @(posedge clk_i)
    count_r <= reset_i ? '0 : count_n;
`else
  always_ff @(posedge clk_i)
    if (reset_i)
      count_r <= '0;
`ifdef BROKEN
    else if (up_i & ~down_i)
`else
    else if (up_i & ~down_i & (count_r != '1))
`endif
      count_r <= count_r + 1'b1;
    else if (down_i & ~up_i & (count_r != '0))
      count_r <= count_r - 1'b1;
`endif

  assign count_o = count_r;
  assign full_o  = (count_r == '1);

endmodule

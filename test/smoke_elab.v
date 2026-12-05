// Stand-in for a DC elaborated netlist: bsg_sv2v's Python stage swaps the
// GTECH cells for RTL
module smoke_elab (a, b, y);
  input a, b;
  output y;
  wire n1;
  GTECH_AND2 U1 (.A(a), .B(b), .Z(n1));
  GTECH_NOT  U2 (.A(n1), .Z(y));
endmodule

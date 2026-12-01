// u0 drives n, a register at the top and u1 load it, r also loads it inside
module blk(input clk, input a, output q);
  reg r;
  always @(posedge clk) r <= ~a & ~r;
  assign q = r;
endmodule
module top(input clk, input a, output y, output z);
  wire n;
  reg t;
  blk u0(.clk(clk), .a(a), .q(n));
  blk u1(.clk(clk), .a(n), .q(y));
  always @(posedge clk) t <= n;
  assign z = t;
endmodule

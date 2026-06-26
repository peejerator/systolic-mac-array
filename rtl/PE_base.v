`timescale 1ns / 1ps

// -------------------------------------------------
// Signed MAC PE - baseline version
//
// This is the simple PE with no valid tracking and no per-PE gating.
// If global en is high, it always shifts and accumulates.
// -------------------------------------------------
module PE_base #(
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32            // must be >= 2*DATA_WIDTH
)(
    input  wire                          clk,
    input  wire                          rst_n,    // async active-low reset
    input  wire                          en,       // global array enable
    input  wire                          clr,      // sync clear accumulator

    input  wire signed [DATA_WIDTH-1:0]  a_in,     // from west
    input  wire signed [DATA_WIDTH-1:0]  b_in,     // from north

    output reg  signed [DATA_WIDTH-1:0]  a_out,    // to east
    output reg  signed [DATA_WIDTH-1:0]  b_out,    // to south
    output reg  signed [ACC_WIDTH-1:0]   acc
);

    // Width check
    initial begin
        if (ACC_WIDTH < 2*DATA_WIDTH) begin
            $error("PE_base: ACC_WIDTH (%0d) must be >= 2*DATA_WIDTH (%0d)",
                   ACC_WIDTH, 2*DATA_WIDTH);
        end
    end

    // Combinational multiplier
    wire signed [2*DATA_WIDTH-1:0] product;
    assign product = a_in * b_in;

    // Sequential logic (Registers)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_out <= {DATA_WIDTH{1'b0}};
            b_out <= {DATA_WIDTH{1'b0}};
            acc   <= {ACC_WIDTH{1'b0}};
        end
        else if (clr) begin
            a_out <= {DATA_WIDTH{1'b0}};
            b_out <= {DATA_WIDTH{1'b0}};
            acc   <= {ACC_WIDTH{1'b0}};
        end
        else if (en) begin
            // No valid check in this baseline PE, just always run when en=1
            a_out <= a_in;
            b_out <= b_in;
            acc   <= acc + {{(ACC_WIDTH - 2*DATA_WIDTH){product[2*DATA_WIDTH-1]}}, product};
        end
        // else en=0, hold state
    end

endmodule
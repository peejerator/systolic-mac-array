`timescale 1ns / 1ps

// -------------------------------------------------
// Signed MAC PE (gated version)
//
// There are 2 enable levels:
//   pe_en = external gate from top-level controller
//   v_in  = internal valid for whether this sample is real
//
// If pe_en is 0, this PE fully holds.
// If pe_en is 1 but v_in is 0, only v_out updates to clear stale valid.
// Actual data path + acc only update when v_in is 1.
// -------------------------------------------------
module PE #(
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32            // must be >= 2*DATA_WIDTH
)(
    input  wire                          clk,
    input  wire                          rst_n,    // async active-low reset
    input  wire                          pe_en,    // external enable for this PE
    input  wire                          clr,      // sync clear

    input  wire signed [DATA_WIDTH-1:0]  a_in,     // from left
    input  wire signed [DATA_WIDTH-1:0]  b_in,     // from top
    input  wire                          v_in,     // valid for this PE input

    output reg  signed [DATA_WIDTH-1:0]  a_out,    // to right
    output reg  signed [DATA_WIDTH-1:0]  b_out,    // to bottom
    output reg                           v_out,    // forwarded valid
    output reg  signed [ACC_WIDTH-1:0]   acc
);

    initial begin
        if (ACC_WIDTH < 2*DATA_WIDTH) begin
            $error("PE: ACC_WIDTH (%0d) must be >= 2*DATA_WIDTH (%0d)",
                   ACC_WIDTH, 2*DATA_WIDTH);
        end
    end

    wire signed [2*DATA_WIDTH-1:0] product;
    assign product = a_in * b_in;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_out <= {DATA_WIDTH{1'b0}};
            b_out <= {DATA_WIDTH{1'b0}};
            v_out <= 1'b0;
            acc   <= {ACC_WIDTH{1'b0}};
        end
        else if (clr) begin
            a_out <= {DATA_WIDTH{1'b0}};
            b_out <= {DATA_WIDTH{1'b0}};
            v_out <= 1'b0;
            acc   <= {ACC_WIDTH{1'b0}};
        end
        else if (pe_en) begin
            // Always update v_out when pe_en is on so stale 1 does not stick
            v_out <= v_in;

            // Only do real datapath work when current sample is valid
            if (v_in) begin
                a_out <= a_in;
                b_out <= b_in;
                acc   <= acc + {{(ACC_WIDTH - 2*DATA_WIDTH){product[2*DATA_WIDTH-1]}},
                                product};
            end
        end
        // else pe_en is 0, so hold all state
    end

endmodule
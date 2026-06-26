`timescale 1ns / 1ps
// -------------------------------------------------
// 2D output-stationary systolic array (baseline)
//
// Computes C = A x B using a ROWS x COLS PE grid.
// Inputs are already skewed by whoever drives this module.
// -------------------------------------------------
module systolic_array #(
    parameter ROWS       = 3,
    parameter COLS       = 3,
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32
)(
    input  wire                                     clk,
    input  wire                                     rst_n,
    input  wire                                     en,
    input  wire                                     clr,

    // West-edge A inputs (already skewed)
    input  wire signed [ROWS*DATA_WIDTH-1:0]        a,   // a[r] at a[r*DW +: DW]

    // North-edge B inputs (already skewed)
    input  wire signed [COLS*DATA_WIDTH-1:0]        b,   // b[c] at b[c*DW +: DW]

    // Output accumulators for all PEs
    output wire signed [ROWS*COLS*ACC_WIDTH-1:0]    acc  // [r][c] at (r*COLS+c)*AW
);

    // Wires between PEs
    wire signed [DATA_WIDTH-1:0] a_bus [0:ROWS-1][0:COLS];
    wire signed [DATA_WIDTH-1:0] b_bus [0:ROWS]  [0:COLS-1];

    genvar r, c;

    // Connect top/left boundaries from input ports
    generate
        for (r = 0; r < ROWS; r = r + 1) begin : west_edge
            assign a_bus[r][0] = a[r*DATA_WIDTH +: DATA_WIDTH];
        end
        for (c = 0; c < COLS; c = c + 1) begin : north_edge
            assign b_bus[0][c] = b[c*DATA_WIDTH +: DATA_WIDTH];
        end
    endgenerate

    // Instantiate PE grid
    generate
        for (r = 0; r < ROWS; r = r + 1) begin : row_gen
            for (c = 0; c < COLS; c = c + 1) begin : col_gen

                PE_base #(
                    .DATA_WIDTH (DATA_WIDTH),
                    .ACC_WIDTH  (ACC_WIDTH)
                ) u_pe (
                    .clk   (clk),
                    .rst_n (rst_n),
                    .en    (en),
                    .clr   (clr),

                    .a_in  (a_bus[r][c]),
                    .b_in  (b_bus[r][c]),

                    .a_out (a_bus[r][c+1]),   // goes to PE on the right
                    .b_out (b_bus[r+1][c]),   // goes to PE below

                    .acc   (acc[(r*COLS + c)*ACC_WIDTH +: ACC_WIDTH])
                );

            end
        end
    endgenerate

endmodule
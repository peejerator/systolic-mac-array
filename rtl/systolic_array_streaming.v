`timescale 1ns / 1ps
// ------------------------------------------------------------
// systolic_array_streaming
//
// Streaming systolic array version.
// Has built-in skew buffers, valid propagation, optional per-PE enable,
// and a done pulse once the last result finishes.
//
// Typical use: reset, clear, stream K samples with valid high, set last
// on final sample, then wait for done.
// ------------------------------------------------------------
module systolic_array_streaming #(
    parameter ROWS       = 4,
    parameter COLS       = 4,
    parameter DATA_WIDTH = 8,
    parameter ACC_WIDTH  = 32
)(
    input  wire                                     clk,
    input  wire                                     rst_n,
    input  wire                                     clr,

    // Global array enable. If 0, skew regs and done pipeline hold.
    input  wire                                     array_en,

    // Streaming input interface
    input  wire                                     valid,
    input  wire                                     last,
    input  wire signed [ROWS*DATA_WIDTH-1:0]        a_col,
    input  wire signed [COLS*DATA_WIDTH-1:0]        b_row,

    // Per-PE external enable mask. Tie all 1s to disable external gating.
    input  wire [ROWS*COLS-1:0]                     pe_en_mask,

    // Outputs
    output reg                                      done,     // 1-cycle pulse
    output wire signed [ROWS*COLS*ACC_WIDTH-1:0]    acc
);

    // Skew buffers for A and B streams
    localparam TOK_W = DATA_WIDTH + 1;  // {valid, data}

    reg [TOK_W-1:0] a_stages [0:ROWS-1][0:ROWS-1];
    reg [TOK_W-1:0] b_stages [0:COLS-1][0:COLS-1];

    integer ri, ci, si;

    // Row skew shift update
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (si = 0; si < ROWS; si = si + 1)
                    a_stages[ri][si] <= {TOK_W{1'b0}};
        end
        else if (clr) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (si = 0; si < ROWS; si = si + 1)
                    a_stages[ri][si] <= {TOK_W{1'b0}};
        end
        else if (array_en) begin
            for (ri = 0; ri < ROWS; ri = ri + 1) begin
                a_stages[ri][0] <= {valid, a_col[ri*DATA_WIDTH +: DATA_WIDTH]};
                for (si = 1; si < ROWS; si = si + 1) begin
                    if (si <= ri)
                        a_stages[ri][si] <= a_stages[ri][si-1];
                    else
                        a_stages[ri][si] <= {TOK_W{1'b0}};
                end
            end
        end
        // else array_en=0, hold
    end

    // Column skew shift update
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (ci = 0; ci < COLS; ci = ci + 1)
                for (si = 0; si < COLS; si = si + 1)
                    b_stages[ci][si] <= {TOK_W{1'b0}};
        end
        else if (clr) begin
            for (ci = 0; ci < COLS; ci = ci + 1)
                for (si = 0; si < COLS; si = si + 1)
                    b_stages[ci][si] <= {TOK_W{1'b0}};
        end
        else if (array_en) begin
            for (ci = 0; ci < COLS; ci = ci + 1) begin
                b_stages[ci][0] <= {valid, b_row[ci*DATA_WIDTH +: DATA_WIDTH]};
                for (si = 1; si < COLS; si = si + 1) begin
                    if (si <= ci)
                        b_stages[ci][si] <= b_stages[ci][si-1];
                    else
                        b_stages[ci][si] <= {TOK_W{1'b0}};
                end
            end
        end
        // else array_en=0, hold
    end

    // Tap stage r for row r, and stage c for col c
    wire signed [DATA_WIDTH-1:0] a_skew_d [0:ROWS-1];
    wire                         a_skew_v [0:ROWS-1];
    wire signed [DATA_WIDTH-1:0] b_skew_d [0:COLS-1];
    wire                         b_skew_v [0:COLS-1];

    genvar gr, gc;
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : a_tap
            assign {a_skew_v[gr], a_skew_d[gr]} = a_stages[gr][gr];
        end
        for (gc = 0; gc < COLS; gc = gc + 1) begin : b_tap
            assign {b_skew_v[gc], b_skew_d[gc]} = b_stages[gc][gc];
        end
    endgenerate

    // PE grid wires for data and valid propagation
    wire signed [DATA_WIDTH-1:0] a_bus  [0:ROWS-1][0:COLS];
    wire                         va_bus [0:ROWS-1][0:COLS];
    wire signed [DATA_WIDTH-1:0] b_bus  [0:ROWS]  [0:COLS-1];
    wire                         vb_bus [0:ROWS]  [0:COLS-1];

    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : west_edge
            assign a_bus[gr][0]  = a_skew_d[gr];
            assign va_bus[gr][0] = a_skew_v[gr];
        end
        for (gc = 0; gc < COLS; gc = gc + 1) begin : north_edge
            assign b_bus[0][gc]  = b_skew_d[gc];
            assign vb_bus[0][gc] = b_skew_v[gc];
        end
    endgenerate

    // Instantiate the PE grid
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : row_gen
            for (gc = 0; gc < COLS; gc = gc + 1) begin : col_gen

                wire pe_v_in      = va_bus[gr][gc] & vb_bus[gr][gc];
                wire this_pe_en   = pe_en_mask[gr*COLS + gc];

                wire signed [DATA_WIDTH-1:0] a_east;
                wire signed [DATA_WIDTH-1:0] b_south;
                wire                         v_forward;

                PE #(
                    .DATA_WIDTH (DATA_WIDTH),
                    .ACC_WIDTH  (ACC_WIDTH)
                ) u_pe (
                    .clk   (clk),
                    .rst_n (rst_n),
                    .pe_en (this_pe_en),
                    .clr   (clr),

                    .a_in  (a_bus[gr][gc]),
                    .b_in  (b_bus[gr][gc]),
                    .v_in  (pe_v_in),

                    .a_out (a_east),
                    .b_out (b_south),
                    .v_out (v_forward),

                    .acc   (acc[(gr*COLS + gc)*ACC_WIDTH +: ACC_WIDTH])
                );

                assign a_bus[gr][gc+1]  = a_east;
                assign va_bus[gr][gc+1] = v_forward;
                assign b_bus[gr+1][gc]  = b_south;
                assign vb_bus[gr+1][gc] = v_forward;

            end
        end
    endgenerate

    // Done pipeline: pulses ROWS+COLS cycles after (valid & last)
    localparam DONE_LAT = ROWS + COLS;

    reg [DONE_LAT-1:0] done_sr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done_sr <= {DONE_LAT{1'b0}};
            done    <= 1'b0;
        end
        else if (clr) begin
            done_sr <= {DONE_LAT{1'b0}};
            done    <= 1'b0;
        end
        else if (array_en) begin
            done_sr <= {done_sr[DONE_LAT-2:0], (valid & last)};
            done    <= done_sr[DONE_LAT-1];
        end
        // else array_en=0, hold done pipeline
    end

endmodule
`timescale 1ns / 1ps
// ------------------------------------------------------------
// wavefront_tracker
//
// This is a shadow valid pipeline that follows the array timing.
// It outputs pe_active so each PE can be enabled only when needed.
// ------------------------------------------------------------
module wavefront_tracker #(
    parameter ROWS = 4,
    parameter COLS = 4
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          clr,        // sync clear (same as array)
    input  wire                          array_en,   // sync enable (same as array)
    input  wire                          valid,      // same valid fed to array

    // One bit per PE, high when that PE should be enabled this cycle
    output wire [ROWS*COLS-1:0]          pe_active
);

    // 1-bit skew shift registers for valid
    reg a_v_stages [0:ROWS-1][0:ROWS-1];
    reg b_v_stages [0:COLS-1][0:COLS-1];

    integer ri, ci, si;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (si = 0; si < ROWS; si = si + 1)
                    a_v_stages[ri][si] <= 1'b0;
        end
        else if (clr) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (si = 0; si < ROWS; si = si + 1)
                    a_v_stages[ri][si] <= 1'b0;
        end
        else if (array_en) begin
            for (ri = 0; ri < ROWS; ri = ri + 1) begin
                a_v_stages[ri][0] <= valid;
                for (si = 1; si < ROWS; si = si + 1) begin
                    if (si <= ri)
                        a_v_stages[ri][si] <= a_v_stages[ri][si-1];
                    else
                        a_v_stages[ri][si] <= 1'b0;
                end
            end
        end
        // else array_en=0, hold
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (ci = 0; ci < COLS; ci = ci + 1)
                for (si = 0; si < COLS; si = si + 1)
                    b_v_stages[ci][si] <= 1'b0;
        end
        else if (clr) begin
            for (ci = 0; ci < COLS; ci = ci + 1)
                for (si = 0; si < COLS; si = si + 1)
                    b_v_stages[ci][si] <= 1'b0;
        end
        else if (array_en) begin
            for (ci = 0; ci < COLS; ci = ci + 1) begin
                b_v_stages[ci][0] <= valid;
                for (si = 1; si < COLS; si = si + 1) begin
                    if (si <= ci)
                        b_v_stages[ci][si] <= b_v_stages[ci][si-1];
                    else
                        b_v_stages[ci][si] <= 1'b0;
                end
            end
        end
        // else array_en=0, hold
    end

    // Tap stage r for row r, and stage c for col c
    wire a_skew_v [0:ROWS-1];
    wire b_skew_v [0:COLS-1];

    genvar gr, gc;
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : a_vtap
            assign a_skew_v[gr] = a_v_stages[gr][gr];
        end
        for (gc = 0; gc < COLS; gc = gc + 1) begin : b_vtap
            assign b_skew_v[gc] = b_v_stages[gc][gc];
        end
    endgenerate

    // Shadow valid signals across the PE grid
    wire va_shadow [0:ROWS-1][0:COLS-1];
    wire vb_shadow [0:ROWS-1][0:COLS-1];
    reg  v_shadow  [0:ROWS-1][0:COLS-1];  // registered shadow of PE v_out

    // Build boundary and interior valid connections
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : va_sh_gen
            for (gc = 0; gc < COLS; gc = gc + 1) begin : va_sh_col
                if (gc == 0)
                    assign va_shadow[gr][gc] = a_skew_v[gr];
                else
                    assign va_shadow[gr][gc] = v_shadow[gr][gc-1];
            end
        end
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : vb_sh_gen
            for (gc = 0; gc < COLS; gc = gc + 1) begin : vb_sh_col
                if (gr == 0)
                    assign vb_shadow[gr][gc] = b_skew_v[gc];
                else
                    assign vb_shadow[gr][gc] = v_shadow[gr-1][gc];
            end
        end
    endgenerate

    // Latch shadow v_out each enabled cycle
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (ci = 0; ci < COLS; ci = ci + 1)
                    v_shadow[ri][ci] <= 1'b0;
        end
        else if (clr) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (ci = 0; ci < COLS; ci = ci + 1)
                    v_shadow[ri][ci] <= 1'b0;
        end
        else if (array_en) begin
            for (ri = 0; ri < ROWS; ri = ri + 1)
                for (ci = 0; ci < COLS; ci = ci + 1)
                    v_shadow[ri][ci] <= va_shadow[ri][ci] & vb_shadow[ri][ci];
        end
        // else array_en=0, hold
    end

    // Enable a PE if either incoming path is active
    generate
        for (gr = 0; gr < ROWS; gr = gr + 1) begin : mask_row
            for (gc = 0; gc < COLS; gc = gc + 1) begin : mask_col
                assign pe_active[gr*COLS + gc] =
                    va_shadow[gr][gc] | vb_shadow[gr][gc];
            end
        end
    endgenerate

endmodule
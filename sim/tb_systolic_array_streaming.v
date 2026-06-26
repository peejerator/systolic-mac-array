`timescale 1ns / 1ps
// ---------------------------------------------------------------------
//  tb_systolic_array_streaming
//
//  Exercises systolic_array_streaming with a small signed 3x3 * 3x3
//  matmul. Caller drives one column of A and one row of B per cycle -
//  no skew, no manual cycle counting. Waits for `done` pulse and
//  checks the final accumulators.
//
//  A (3x3):              B (3x3):
//  [ -2,  1,  3 ]        [  5, -3,  7 ]
//  [  3, -4,  2 ]   x    [  1,  2, -1 ]
//  [ -1,  0,  5 ]        [ -2,  4,  3 ]
//
//  Expected C = A * B:
//    [ -15,  20,  -6 ]
//    [   7,  -9,  31 ]
//    [ -15,  23,   8 ]
// ---------------------------------------------------------------------
module tb_systolic_array_streaming;

    parameter ROWS = 3, COLS = 3, K = 3, DW = 8, AW = 32;

    reg clk, rst_n, clr;
    reg valid, last;
    reg signed [ROWS*DW-1:0] a_col;
    reg signed [COLS*DW-1:0] b_row;
    reg [ROWS*COLS-1:0]      pe_en_mask;

    wire done;
    wire signed [ROWS*COLS*AW-1:0] acc;

    // Full matrices for reference - A[r][k], B[k][c]
    reg signed [DW-1:0] A_mat [0:ROWS-1][0:K-1];
    reg signed [DW-1:0] B_mat [0:K-1][0:COLS-1];

    function signed [AW-1:0] get_acc;
        input integer r, c;
        begin
            get_acc = acc[((r*COLS)+c)*AW +: AW];
        end
    endfunction

    systolic_array_streaming #(
        .ROWS       (ROWS),
        .COLS       (COLS),
        .DATA_WIDTH (DW),
        .ACC_WIDTH  (AW)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .clr        (clr),
        .valid      (valid),
        .last       (last),
        .a_col      (a_col),
        .b_row      (b_row),
        .pe_en_mask (pe_en_mask),
        .done       (done),
        .acc        (acc)
    );

    always #5 clk = ~clk;

    integer r, c, k;
    integer errors;

    initial begin
        clk = 0; rst_n = 0; clr = 0;
        valid = 0; last = 0; a_col = 0; b_row = 0;
        pe_en_mask = {(ROWS*COLS){1'b1}};  // baseline: no external gating
        errors = 0;

        // Populate A and B
        A_mat[0][0] = -2; A_mat[0][1] =  1; A_mat[0][2] =  3;
        A_mat[1][0] =  3; A_mat[1][1] = -4; A_mat[1][2] =  2;
        A_mat[2][0] = -1; A_mat[2][1] =  0; A_mat[2][2] =  5;

        B_mat[0][0] =  5; B_mat[0][1] = -3; B_mat[0][2] =  7;
        B_mat[1][0] =  1; B_mat[1][1] =  2; B_mat[1][2] = -1;
        B_mat[2][0] = -2; B_mat[2][1] =  4; B_mat[2][2] =  3;

        // Release reset
        #20 rst_n = 1;
        @(posedge clk); #1;

        // Clear accumulators
        clr = 1; @(posedge clk); #1; clr = 0;

        // Stream K column/row pairs - aligned, no skew needed
        for (k = 0; k < K; k = k + 1) begin
            for (r = 0; r < ROWS; r = r + 1)
                a_col[r*DW +: DW] = A_mat[r][k];
            for (c = 0; c < COLS; c = c + 1)
                b_row[c*DW +: DW] = B_mat[k][c];
            valid = 1;
            last  = (k == K-1);
            @(posedge clk); #1;
        end
        valid = 0; last = 0; a_col = 0; b_row = 0;

        // Wait for done pulse (should fire ROWS+COLS cycles after last)
        wait (done == 1'b1);
        @(posedge clk); #1;   // settle after done pulse

        // Display result
        $display("---- Result C = A * B ----");
        for (r = 0; r < ROWS; r = r + 1) begin
            $write("  [");
            for (c = 0; c < COLS; c = c + 1) begin
                $write("%5d", get_acc(r, c));
                if (c !== COLS-1) $write(",");
            end
            $display(" ]");
        end

        // Spot checks
        if (get_acc(0,0) !== -15) begin $error("C[0][0] = %0d, expected -15", get_acc(0,0)); errors = errors + 1; end
        if (get_acc(0,1) !==  20) begin $error("C[0][1] = %0d, expected  20", get_acc(0,1)); errors = errors + 1; end
        if (get_acc(0,2) !==  -6) begin $error("C[0][2] = %0d, expected  -6", get_acc(0,2)); errors = errors + 1; end
        if (get_acc(1,0) !==   7) begin $error("C[1][0] = %0d, expected   7", get_acc(1,0)); errors = errors + 1; end
        if (get_acc(1,1) !==  -9) begin $error("C[1][1] = %0d, expected  -9", get_acc(1,1)); errors = errors + 1; end
        if (get_acc(1,2) !==  31) begin $error("C[1][2] = %0d, expected  31", get_acc(1,2)); errors = errors + 1; end
        if (get_acc(2,0) !== -15) begin $error("C[2][0] = %0d, expected -15", get_acc(2,0)); errors = errors + 1; end
        if (get_acc(2,1) !==  23) begin $error("C[2][1] = %0d, expected  23", get_acc(2,1)); errors = errors + 1; end
        if (get_acc(2,2) !==   8) begin $error("C[2][2] = %0d, expected   8", get_acc(2,2)); errors = errors + 1; end

        // Clear test
        clr = 1; @(posedge clk); #1; clr = 0;
        @(posedge clk); #1;
        if (get_acc(0,0) !== 0 || get_acc(2,2) !== 0) begin
            $error("CLR failed: acc[0][0]=%0d, acc[2][2]=%0d",
                   get_acc(0,0), get_acc(2,2));
            errors = errors + 1;
        end

        if (errors == 0) $display("==== TEST PASSED ====");
        else             $display("==== TEST FAILED (%0d errors) ====", errors);

        $finish;
    end

endmodule
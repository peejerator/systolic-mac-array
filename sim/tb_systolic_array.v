`timescale 1ns / 1ps
// -------------------------------------------------
// Testbench for 3x3 signed systolic array
//
//  A (3x3):              B (3x3):
//  [ -2,  1,  3 ]        [  5, -3,  7 ]
//  [  3, -4,  2 ]   x    [  1,  2, -1 ]
//  [ -1,  0,  5 ]        [ -2,  4,  3 ]
//
//  Expected C = A x B:
//    C[0][0] = -15, C[0][1] =  20, C[0][2] =  -6
//    C[1][0] =   7, C[1][1] =  -9, C[1][2] =  31
//    C[2][0] = -15, C[2][1] =  23, C[2][2] =   8
// ---------------------------------------------
module tb_systolic_array;

    parameter ROWS = 3, COLS = 3, K = 3, DW = 8, AW = 32;
    parameter FEED_CYCLES = K + ROWS + COLS - 2;   // = 7 for 3x3, K=3

    reg clk, rst_n, en, clr;

    // Full matrices (flattened)
    reg signed [ROWS*K*DW-1:0]      A_mat;
    reg signed [K*COLS*DW-1:0]      B_mat;

    // Per-cycle skewed feeds into array boundaries
    reg signed [ROWS*DW-1:0]        a_row;  // one value per row
    reg signed [COLS*DW-1:0]        b_col;  // one value per col

    wire signed [ROWS*COLS*AW-1:0]  acc;

    function signed [AW-1:0] get_acc;
        input integer r, c;
        begin
            get_acc = acc[((r*COLS)+c)*AW +: AW];
        end
    endfunction

    systolic_array #(
        .ROWS       (ROWS),
        .COLS       (COLS),
        .DATA_WIDTH (DW),
        .ACC_WIDTH  (AW)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .en    (en),
        .clr   (clr),
        .a     (a_row),
        .b     (b_col),
        .acc   (acc)
    );

    always #5 clk = ~clk;

    integer r, c, k, t, kr, kc;
    integer errors;

    initial begin
        clk = 0; rst_n = 0; en = 0; clr = 0;
        a_row = 0; b_col = 0;
        errors = 0;

        // Load test matrices
        A_mat[(0*K+0)*DW +: DW] = 8'shFE; // A[0][0] = -2
        A_mat[(0*K+1)*DW +: DW] = 8'sh01; // A[0][1] =  1
        A_mat[(0*K+2)*DW +: DW] = 8'sh03; // A[0][2] =  3
        A_mat[(1*K+0)*DW +: DW] = 8'sh03; // A[1][0] =  3
        A_mat[(1*K+1)*DW +: DW] = 8'shFC; // A[1][1] = -4
        A_mat[(1*K+2)*DW +: DW] = 8'sh02; // A[1][2] =  2
        A_mat[(2*K+0)*DW +: DW] = 8'shFF; // A[2][0] = -1
        A_mat[(2*K+1)*DW +: DW] = 8'sh00; // A[2][1] =  0
        A_mat[(2*K+2)*DW +: DW] = 8'sh05; // A[2][2] =  5

        B_mat[(0*COLS+0)*DW +: DW] = 8'sh05; // B[0][0] =  5
        B_mat[(0*COLS+1)*DW +: DW] = 8'shFD; // B[0][1] = -3
        B_mat[(0*COLS+2)*DW +: DW] = 8'sh07; // B[0][2] =  7
        B_mat[(1*COLS+0)*DW +: DW] = 8'sh01; // B[1][0] =  1
        B_mat[(1*COLS+1)*DW +: DW] = 8'sh02; // B[1][1] =  2
        B_mat[(1*COLS+2)*DW +: DW] = 8'shFF; // B[1][2] = -1
        B_mat[(2*COLS+0)*DW +: DW] = 8'shFE; // B[2][0] = -2
        B_mat[(2*COLS+1)*DW +: DW] = 8'sh04; // B[2][1] =  4
        B_mat[(2*COLS+2)*DW +: DW] = 8'sh03; // B[2][2] =  3

        // Print A
        $display("---- Matrix A ----");
        for (r = 0; r < ROWS; r = r + 1) begin
            $write("  [");
            for (k = 0; k < K; k = k + 1) begin
                $write("%4d", $signed(A_mat[(r*K+k)*DW +: DW]));
                if (k !== K-1) $write(",");
            end
            $display(" ]");
        end

        // Print B
        $display("---- Matrix B ----");
        for (k = 0; k < K; k = k + 1) begin
            $write("  [");
            for (c = 0; c < COLS; c = c + 1) begin
                $write("%4d", $signed(B_mat[(k*COLS+c)*DW +: DW]));
                if (c !== COLS-1) $write(",");
            end
            $display(" ]");
        end

        // Release reset
        #20 rst_n = 1;
        @(posedge clk); #1;

        // Clear accumulators before starting
        clr = 1; @(posedge clk); #1; clr = 0;

        // Feed skewed inputs cycle by cycle
        en = 1;
        for (t = 0; t < FEED_CYCLES; t = t + 1) begin
            for (r = 0; r < ROWS; r = r + 1) begin
                kr = t - r;
                if (kr >= 0 && kr < K)
                    a_row[r*DW +: DW] = A_mat[(r*K + kr)*DW +: DW];
                else
                    a_row[r*DW +: DW] = {DW{1'b0}};
            end
            for (c = 0; c < COLS; c = c + 1) begin
                kc = t - c;
                if (kc >= 0 && kc < K)
                    b_col[c*DW +: DW] = B_mat[(kc*COLS + c)*DW +: DW];
                else
                    b_col[c*DW +: DW] = {DW{1'b0}};
            end
            @(posedge clk); #1;
        end
        en = 0;
        a_row = 0; b_col = 0;

        // One extra cycle for final register update
        @(posedge clk); #1;

        // Print result matrix
        $display("---- Result matrix C = A x B ----");
        for (r = 0; r < ROWS; r = r + 1) begin
            $write("  [");
            for (c = 0; c < COLS; c = c + 1) begin
                $write("%5d", get_acc(r, c));
                if (c !== COLS-1) $write(",");
            end
            $display(" ]");
        end

        // Spot checks
        if (get_acc(0,0) !== -15) begin $error("C[0][0] mismatch (got %0d)", get_acc(0,0)); errors = errors + 1; end
        if (get_acc(0,1) !==  20) begin $error("C[0][1] mismatch (got %0d)", get_acc(0,1)); errors = errors + 1; end
        if (get_acc(0,2) !==  -6) begin $error("C[0][2] mismatch (got %0d)", get_acc(0,2)); errors = errors + 1; end
        if (get_acc(1,0) !==   7) begin $error("C[1][0] mismatch (got %0d)", get_acc(1,0)); errors = errors + 1; end
        if (get_acc(1,1) !==  -9) begin $error("C[1][1] mismatch (got %0d)", get_acc(1,1)); errors = errors + 1; end
        if (get_acc(1,2) !==  31) begin $error("C[1][2] mismatch (got %0d)", get_acc(1,2)); errors = errors + 1; end
        if (get_acc(2,0) !== -15) begin $error("C[2][0] mismatch (got %0d)", get_acc(2,0)); errors = errors + 1; end
        if (get_acc(2,1) !==  23) begin $error("C[2][1] mismatch (got %0d)", get_acc(2,1)); errors = errors + 1; end
        if (get_acc(2,2) !==   8) begin $error("C[2][2] mismatch (got %0d)", get_acc(2,2)); errors = errors + 1; end

        if (errors == 0)
            $display("All spot-checks passed.");
        else
            $display("FAILED: %0d spot-check error(s).", errors);

        // Clear check
        clr = 1; @(posedge clk); #1; clr = 0;
        @(posedge clk); #1;
        if (get_acc(0,0) !== 0) begin
            $error("CLR failed (acc[0][0] = %0d)", get_acc(0,0));
            errors = errors + 1;
        end else begin
            $display("Clear verified.");
        end

        if (errors == 0) $display("==== TEST PASSED ====");
        else             $display("==== TEST FAILED (%0d errors) ====", errors);

        $finish;
    end

endmodule
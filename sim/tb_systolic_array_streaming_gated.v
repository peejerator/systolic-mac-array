`timescale 1ns / 1ps
// ---------------------------------------------------------------------
//  tb_systolic_array_streaming_gated
//
//  Runs the 3x3 * 3x3 matmul twice:
//    (1) Ungated baseline: pe_en_mask tied to all-1s. All PE flops
//        toggle on every cycle.
//    (2) Wavefront-gated: pe_en_mask driven by wavefront_tracker.
//        PE flops only toggle on cycles when valid data is at their
//        inputs. Result MUST match the ungated baseline.
//
//  Also instruments a simple "active cycle count" per PE so we can
//  see how much gating we're actually getting. In a 3x3 with K=3,
//  an ungated PE toggles ~ROWS+COLS+K-1 = 8 cycles per batch
//  (including drain), while a gated PE should toggle exactly K=3
//  cycles. That's the savings headline.
// ---------------------------------------------------------------------
module tb_systolic_array_streaming_gated;

    parameter ROWS = 3, COLS = 3, K = 3, DW = 8, AW = 32;

    reg clk, rst_n, clr;
    reg valid, last;
    reg signed [ROWS*DW-1:0] a_col;
    reg signed [COLS*DW-1:0] b_row;

    // Two mask drivers - selectable
    reg use_gating;
    wire [ROWS*COLS-1:0] pe_active_from_tracker;
    wire [ROWS*COLS-1:0] pe_en_mask =
        use_gating ? pe_active_from_tracker : {(ROWS*COLS){1'b1}};

    wire done;
    wire signed [ROWS*COLS*AW-1:0] acc;

    // Reference matrices
    reg signed [DW-1:0] A_mat [0:ROWS-1][0:K-1];
    reg signed [DW-1:0] B_mat [0:K-1][0:COLS-1];

    function signed [AW-1:0] get_acc;
        input integer r, c;
        begin
            get_acc = acc[((r*COLS)+c)*AW +: AW];
        end
    endfunction

    // DUT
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

    // Wavefront tracker (shadow pipeline)
    wavefront_tracker #(
        .ROWS (ROWS),
        .COLS (COLS)
    ) tracker (
        .clk       (clk),
        .rst_n     (rst_n),
        .clr       (clr),
        .valid     (valid),
        .pe_active (pe_active_from_tracker)
    );

    // Activity counters - one per PE, counts cycles pe_en_mask was high
    integer active_cycles [0:ROWS*COLS-1];
    integer i;

    always @(posedge clk) begin
        if (!rst_n || clr) begin
            for (i = 0; i < ROWS*COLS; i = i + 1)
                active_cycles[i] <= 0;
        end else begin
            for (i = 0; i < ROWS*COLS; i = i + 1)
                if (pe_en_mask[i])
                    active_cycles[i] <= active_cycles[i] + 1;
        end
    end

    always #5 clk = ~clk;

    integer r, c, k;
    integer errors;
    integer total_active;

    // Run one matmul batch and check result + report activity
    task run_batch;
        input         gating_on;
        input [255:0] label;  // up to 32 chars
        begin
            use_gating = gating_on;

            @(posedge clk); #1;
            clr = 1; @(posedge clk); #1; clr = 0;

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

            wait (done == 1'b1);
            @(posedge clk); #1;

            $display("---- %0s: C = A * B ----", label);
            for (r = 0; r < ROWS; r = r + 1) begin
                $write("  [");
                for (c = 0; c < COLS; c = c + 1) begin
                    $write("%5d", get_acc(r, c));
                    if (c !== COLS-1) $write(",");
                end
                $display(" ]");
            end

            if (get_acc(0,0) !== -15) begin $error("%0s C[0][0] bad", label); errors = errors + 1; end
            if (get_acc(0,1) !==  20) begin $error("%0s C[0][1] bad", label); errors = errors + 1; end
            if (get_acc(0,2) !==  -6) begin $error("%0s C[0][2] bad", label); errors = errors + 1; end
            if (get_acc(1,0) !==   7) begin $error("%0s C[1][0] bad", label); errors = errors + 1; end
            if (get_acc(1,1) !==  -9) begin $error("%0s C[1][1] bad", label); errors = errors + 1; end
            if (get_acc(1,2) !==  31) begin $error("%0s C[1][2] bad", label); errors = errors + 1; end
            if (get_acc(2,0) !== -15) begin $error("%0s C[2][0] bad", label); errors = errors + 1; end
            if (get_acc(2,1) !==  23) begin $error("%0s C[2][1] bad", label); errors = errors + 1; end
            if (get_acc(2,2) !==   8) begin $error("%0s C[2][2] bad", label); errors = errors + 1; end

            total_active = 0;
            $display("  Active cycles per PE (row-major):");
            for (r = 0; r < ROWS; r = r + 1) begin
                $write("   ");
                for (c = 0; c < COLS; c = c + 1) begin
                    $write("%4d", active_cycles[r*COLS+c]);
                    total_active = total_active + active_cycles[r*COLS+c];
                end
                $display("");
            end
            $display("  Total active cycles (sum over all PEs): %0d", total_active);
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; clr = 0;
        valid = 0; last = 0; a_col = 0; b_row = 0;
        use_gating = 0;
        errors = 0;
        for (i = 0; i < ROWS*COLS; i = i + 1)
            active_cycles[i] = 0;

        A_mat[0][0] = -2; A_mat[0][1] =  1; A_mat[0][2] =  3;
        A_mat[1][0] =  3; A_mat[1][1] = -4; A_mat[1][2] =  2;
        A_mat[2][0] = -1; A_mat[2][1] =  0; A_mat[2][2] =  5;

        B_mat[0][0] =  5; B_mat[0][1] = -3; B_mat[0][2] =  7;
        B_mat[1][0] =  1; B_mat[1][1] =  2; B_mat[1][2] = -1;
        B_mat[2][0] = -2; B_mat[2][1] =  4; B_mat[2][2] =  3;

        #20 rst_n = 1;

        run_batch(1'b0, "UNGATED");
        run_batch(1'b1, "WAVEFRONT-GATED");

        if (errors == 0) $display("==== ALL TESTS PASSED ====");
        else             $display("==== FAILED (%0d errors) ====", errors);

        $finish;
    end

endmodule
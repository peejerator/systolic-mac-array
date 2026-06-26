`timescale 1ns / 1ps
// ---------------------------------------------------------------------
//  tb_top_mac_accelerator_single
//
//  Runs exactly ONE (workload, config) combination, selected by
//  parameters at elaboration time. Designed to be driven from a tcl
//  script that wraps SAIF capture around each simulation run:
//
//    For each of 12 (workload, config) combinations:
//      - Elaborate with WL/CFG overrides
//      - open_saif <filename>
//      - log_saif [get_objects -r /*]
//      - run (testbench completes)
//      - close_saif
//
//  Workload encodings (parameter WL_SELECT):
//    0 = steady   (no inter-batch idle)
//    1 = bursty   (short idle gaps, trigger HALF)
//    2 = idle     (long idle gaps, trigger SLEEP)
//
//  Config encodings (parameter CFG_SELECT):
//    0 = ungated     (power_modes_en=0)
//    1 = gated_full  (forced FULL)
//    2 = gated_half  (forced HALF)
//    3 = gated_auto  (auto-mode via monitor)
//
//  At end of run, prints a CSV summary line like tb_top_mac_accelerator_bench
//  so the tcl driver can grep simulation output for results alongside
//  the SAIF capture.
// ---------------------------------------------------------------------
module tb_top_mac_accelerator_single;

    // ---- Selection parameters (overridden via -generic_top by xelab) ----
    parameter WL_SELECT  = 0;
    parameter CFG_SELECT = 1;

    // ---- Fixed test parameters ----
    localparam ROWS = 3, COLS = 3, K = 3, DW = 8, AW = 32;
    localparam IDLE_TO_HALF = 4, IDLE_TO_SLEEP = 16;
    localparam BATCHES_PER_RUN = 8;
    localparam STEADY_GAP = 0;
    localparam BURSTY_GAP = IDLE_TO_HALF + 2;
    localparam IDLE_GAP   = IDLE_TO_SLEEP + 4;

    reg clk, rst_n, clr;
    reg power_modes_en;
    reg mode_override_en;
    reg [1:0] mode_override_val;
    reg valid_in, last_in;
    reg signed [ROWS*DW-1:0] a_col;
    reg signed [COLS*DW-1:0] b_row;

    wire ready, done;
    wire signed [ROWS*COLS*AW-1:0] acc;
    wire [1:0] mode_observed;

    top_mac_accelerator #(
        .ROWS          (ROWS),
        .COLS          (COLS),
        .DATA_WIDTH    (DW),
        .ACC_WIDTH     (AW),
        .IDLE_TO_HALF  (IDLE_TO_HALF),
        .IDLE_TO_SLEEP (IDLE_TO_SLEEP)
    ) dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .clr               (clr),
        .power_modes_en    (power_modes_en),
        .mode_override_en  (mode_override_en),
        .mode_override_val (mode_override_val),
        .valid_in          (valid_in),
        .last_in           (last_in),
        .a_col             (a_col),
        .b_row             (b_row),
        .ready             (ready),
        .done              (done),
        .acc               (acc),
        .mode_observed     (mode_observed)
    );

    reg signed [DW-1:0] A_mat [0:ROWS-1][0:K-1];
    reg signed [DW-1:0] B_mat [0:K-1][0:COLS-1];

    function signed [AW-1:0] get_acc;
        input integer r, c;
        begin
            get_acc = acc[((r*COLS)+c)*AW +: AW];
        end
    endfunction

    // ---- Counters ----
    integer total_cycles, go_cycles, stall_cycles, pe_cycles;
    integer full_cycles, half_cycles, sleep_cycles;
    integer popcount;
    integer i;
    reg counting;

    always @(posedge clk) begin
        if (!rst_n) begin
            total_cycles <= 0;
            go_cycles    <= 0;
            stall_cycles <= 0;
            pe_cycles    <= 0;
            full_cycles  <= 0;
            half_cycles  <= 0;
            sleep_cycles <= 0;
        end else if (counting) begin
            total_cycles <= total_cycles + 1;
            if (dut.final_array_en) go_cycles    <= go_cycles + 1;
            else                    stall_cycles <= stall_cycles + 1;

            popcount = 0;
            for (i = 0; i < ROWS*COLS; i = i + 1)
                if (dut.final_mask[i])
                    popcount = popcount + 1;
            pe_cycles <= pe_cycles + popcount;

            case (mode_observed)
                2'b00: full_cycles  <= full_cycles  + 1;
                2'b01: half_cycles  <= half_cycles  + 1;
                2'b10: sleep_cycles <= sleep_cycles + 1;
                default: ;
            endcase
        end
    end

    always #5 clk = ~clk;

    integer r, c, k;
    integer errors;

    task send_sample;
        input integer k_idx;
        begin
            for (r = 0; r < ROWS; r = r + 1)
                a_col[r*DW +: DW] = A_mat[r][k_idx];
            for (c = 0; c < COLS; c = c + 1)
                b_row[c*DW +: DW] = B_mat[k_idx][c];
            valid_in = 1'b1;
            last_in  = (k_idx == K-1);
            @(posedge clk);
            while (!ready) @(posedge clk);
            #1;
        end
    endtask

    task do_one_batch;
        output integer ok;
        begin
            clr = 1; @(posedge clk); #1; clr = 0;
            for (k = 0; k < K; k = k + 1)
                send_sample(k);
            valid_in = 0; last_in = 0; a_col = 0; b_row = 0;
            wait (done == 1'b1);
            @(posedge clk); #1;

            ok = 1;
            if (get_acc(0,0) !== -15) ok = 0;
            if (get_acc(0,1) !==  20) ok = 0;
            if (get_acc(0,2) !==  -6) ok = 0;
            if (get_acc(1,0) !==   7) ok = 0;
            if (get_acc(1,1) !==  -9) ok = 0;
            if (get_acc(1,2) !==  31) ok = 0;
            if (get_acc(2,0) !== -15) ok = 0;
            if (get_acc(2,1) !==  23) ok = 0;
            if (get_acc(2,2) !==   8) ok = 0;
        end
    endtask

    task idle_cycles;
        input integer n;
        integer gi;
        begin
            for (gi = 0; gi < n; gi = gi + 1) begin
                @(posedge clk); #1;
            end
        end
    endtask

    integer b, ok_this, gap_cycles;

    initial begin
        clk = 0; rst_n = 0; clr = 0;
        valid_in = 0; last_in = 0; a_col = 0; b_row = 0;
        counting = 0;
        errors = 0;

        // Configure per CFG_SELECT
        case (CFG_SELECT)
            0: begin
                power_modes_en = 0; mode_override_en = 0; mode_override_val = 2'b00;
            end
            1: begin
                power_modes_en = 1; mode_override_en = 1; mode_override_val = 2'b00;
            end
            2: begin
                power_modes_en = 1; mode_override_en = 1; mode_override_val = 2'b01;
            end
            3: begin
                power_modes_en = 1; mode_override_en = 0; mode_override_val = 2'b00;
            end
            default: begin
                power_modes_en = 0; mode_override_en = 0; mode_override_val = 2'b00;
            end
        endcase

        // Configure per WL_SELECT
        case (WL_SELECT)
            0: gap_cycles = STEADY_GAP;
            1: gap_cycles = BURSTY_GAP;
            2: gap_cycles = IDLE_GAP;
            default: gap_cycles = 0;
        endcase

        A_mat[0][0] = -2; A_mat[0][1] =  1; A_mat[0][2] =  3;
        A_mat[1][0] =  3; A_mat[1][1] = -4; A_mat[1][2] =  2;
        A_mat[2][0] = -1; A_mat[2][1] =  0; A_mat[2][2] =  5;

        B_mat[0][0] =  5; B_mat[0][1] = -3; B_mat[0][2] =  7;
        B_mat[1][0] =  1; B_mat[1][1] =  2; B_mat[1][2] = -1;
        B_mat[2][0] = -2; B_mat[2][1] =  4; B_mat[2][2] =  3;

        #20 rst_n = 1;
        @(posedge clk); #1;

        counting = 1;
        for (b = 0; b < BATCHES_PER_RUN; b = b + 1) begin
            do_one_batch(ok_this);
            if (!ok_this) errors = errors + 1;
            if (gap_cycles > 0) idle_cycles(gap_cycles);
        end
        counting = 0;
        @(posedge clk); #1;

        // CSV line: tcl script can grep for this
        $write("CSV,");
        case (WL_SELECT)
            0: $write("steady,");
            1: $write("bursty,");
            2: $write("idle,");
            default: $write("?,");
        endcase
        case (CFG_SELECT)
            0: $write("ungated,");
            1: $write("gated_full,");
            2: $write("gated_half,");
            3: $write("gated_auto,");
            default: $write("?,");
        endcase
        $display("%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                 BATCHES_PER_RUN - errors,
                 total_cycles, go_cycles, stall_cycles, pe_cycles,
                 full_cycles, half_cycles, sleep_cycles, errors);

        $finish;
    end

endmodule
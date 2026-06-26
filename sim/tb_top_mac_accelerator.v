`timescale 1ns / 1ps
// ------------------------------------------------------------
// tb_top_mac_accelerator
//
// Benchmark testbench for top_mac_accelerator.
// Runs 3 workload styles x 4 configs and prints stats.
// ------------------------------------------------------------
module tb_top_mac_accelerator;

    localparam ROWS = 3, COLS = 3, K = 3, DW = 8, AW = 32;
    localparam IDLE_TO_HALF = 4, IDLE_TO_SLEEP = 16;

    // Workload IDs
    localparam [1:0] WL_STEADY = 2'b00;
    localparam [1:0] WL_BURSTY = 2'b01;
    localparam [1:0] WL_IDLE   = 2'b10;

    // Config IDs
    localparam [1:0] CFG_UNGATED = 2'b00;
    localparam [1:0] CFG_FULL    = 2'b01;
    localparam [1:0] CFG_HALF    = 2'b10;
    localparam [1:0] CFG_AUTO    = 2'b11;

    // How many batches per run
    localparam BATCHES_PER_RUN = 8;

    // STEADY: 0 gap (back-to-back)
    // BURSTY: long enough to reach HALF but not SLEEP
    // IDLE:   long enough to reach SLEEP
    localparam STEADY_GAP = 0;
    localparam BURSTY_GAP = IDLE_TO_HALF + 2;     // 6 cycles
    localparam IDLE_GAP   = IDLE_TO_SLEEP + 4;    // 20 cycles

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

    // Persistent run counters
    integer run_total_cycles;
    integer run_go_cycles;
    integer run_stall_cycles;
    integer run_pe_cycles;
    integer run_full_cycles;
    integer run_half_cycles;
    integer run_sleep_cycles;
    integer run_batches_done;
    integer run_errors;

    integer i;
    integer popcount;
    reg counting;    // 1 = track stats, 0 = pause tracking

    always @(posedge clk) begin
        if (!rst_n) begin
            run_total_cycles <= 0;
            run_go_cycles    <= 0;
            run_stall_cycles <= 0;
            run_pe_cycles    <= 0;
            run_full_cycles  <= 0;
            run_half_cycles  <= 0;
            run_sleep_cycles <= 0;
        end else if (counting) begin
            run_total_cycles <= run_total_cycles + 1;
            if (dut.final_array_en) run_go_cycles    <= run_go_cycles + 1;
            else                    run_stall_cycles <= run_stall_cycles + 1;

            // Count active PEs this cycle using popcount
            popcount = 0;
            for (i = 0; i < ROWS*COLS; i = i + 1)
                if (dut.final_mask[i])
                    popcount = popcount + 1;
            run_pe_cycles <= run_pe_cycles + popcount;

            case (mode_observed)
                2'b00: run_full_cycles  <= run_full_cycles  + 1;
                2'b01: run_half_cycles  <= run_half_cycles  + 1;
                2'b10: run_sleep_cycles <= run_sleep_cycles + 1;
                default: ;  // reserved mode
            endcase
        end
    end

    always #5 clk = ~clk;

    integer r, c, k;

    // Helper tasks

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

            // Result check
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

    // Run one (workload, config) combo and emit one stat row
    task run_workload;
        input [1:0] workload;
        input [1:0] cfg;
        integer b, ok_this, gap_cycles;
        integer snap_total, snap_go, snap_stall, snap_pe;
        integer snap_full, snap_half, snap_sleep;
        begin
            // Configure DUT for selected mode
            case (cfg)
                CFG_UNGATED: begin
                    power_modes_en    = 0;
                    mode_override_en  = 0;
                    mode_override_val = 2'b00;
                end
                CFG_FULL: begin
                    power_modes_en    = 1;
                    mode_override_en  = 1;
                    mode_override_val = 2'b00;
                end
                CFG_HALF: begin
                    power_modes_en    = 1;
                    mode_override_en  = 1;
                    mode_override_val = 2'b01;
                end
                CFG_AUTO: begin
                    power_modes_en    = 1;
                    mode_override_en  = 0;
                    mode_override_val = 2'b00;
                end
            endcase

            case (workload)
                WL_STEADY: gap_cycles = STEADY_GAP;
                WL_BURSTY: gap_cycles = BURSTY_GAP;
                WL_IDLE  : gap_cycles = IDLE_GAP;
                default  : gap_cycles = 0;
            endcase

            // Snapshot counters before this run
            @(posedge clk); #1;
            snap_total = run_total_cycles;
            snap_go    = run_go_cycles;
            snap_stall = run_stall_cycles;
            snap_pe    = run_pe_cycles;
            snap_full  = run_full_cycles;
            snap_half  = run_half_cycles;
            snap_sleep = run_sleep_cycles;

            counting = 1;
            run_batches_done = 0;
            run_errors = 0;

            for (b = 0; b < BATCHES_PER_RUN; b = b + 1) begin
                do_one_batch(ok_this);
                if (!ok_this) run_errors = run_errors + 1;
                else          run_batches_done = run_batches_done + 1;
                if (gap_cycles > 0)
                    idle_cycles(gap_cycles);
            end

            counting = 0;
            @(posedge clk); #1;

            // Emit one stat row:
            // workload,config,batches,total,go,stall,pe,full,half,sleep,errors
            case (workload)
                WL_STEADY: $write("steady,");
                WL_BURSTY: $write("bursty,");
                WL_IDLE  : $write("idle,");
                default  : $write("?,");
            endcase
            case (cfg)
                CFG_UNGATED: $write("ungated,");
                CFG_FULL   : $write("gated_full,");
                CFG_HALF   : $write("gated_half,");
                CFG_AUTO   : $write("gated_auto,");
                default    : $write("?,");
            endcase
            $display("%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d",
                     run_batches_done,
                     run_total_cycles - snap_total,
                     run_go_cycles    - snap_go,
                     run_stall_cycles - snap_stall,
                     run_pe_cycles    - snap_pe,
                     run_full_cycles  - snap_full,
                     run_half_cycles  - snap_half,
                     run_sleep_cycles - snap_sleep,
                     run_errors);
        end
    endtask

    // Main sequence

    initial begin
        clk = 0; rst_n = 0; clr = 0;
        power_modes_en = 0; mode_override_en = 0; mode_override_val = 2'b00;
        valid_in = 0; last_in = 0; a_col = 0; b_row = 0;
        counting = 0;

        A_mat[0][0] = -2; A_mat[0][1] =  1; A_mat[0][2] =  3;
        A_mat[1][0] =  3; A_mat[1][1] = -4; A_mat[1][2] =  2;
        A_mat[2][0] = -1; A_mat[2][1] =  0; A_mat[2][2] =  5;

        B_mat[0][0] =  5; B_mat[0][1] = -3; B_mat[0][2] =  7;
        B_mat[1][0] =  1; B_mat[1][1] =  2; B_mat[1][2] = -1;
        B_mat[2][0] = -2; B_mat[2][1] =  4; B_mat[2][2] =  3;

        #20 rst_n = 1;
        @(posedge clk); #1;

        // Stat header
        $display("workload,config,batches,total_cyc,go_cyc,stall_cyc,pe_cyc,full_cyc,half_cyc,sleep_cyc,errors");

        // 3 workloads x 4 configs = 12 total runs
        run_workload(WL_STEADY, CFG_UNGATED);
        run_workload(WL_STEADY, CFG_FULL);
        run_workload(WL_STEADY, CFG_HALF);
        run_workload(WL_STEADY, CFG_AUTO);

        run_workload(WL_BURSTY, CFG_UNGATED);
        run_workload(WL_BURSTY, CFG_FULL);
        run_workload(WL_BURSTY, CFG_HALF);
        run_workload(WL_BURSTY, CFG_AUTO);

        run_workload(WL_IDLE,   CFG_UNGATED);
        run_workload(WL_IDLE,   CFG_FULL);
        run_workload(WL_IDLE,   CFG_HALF);
        run_workload(WL_IDLE,   CFG_AUTO);

        $display("---- benchmark complete ----");
        $finish;
    end

endmodule
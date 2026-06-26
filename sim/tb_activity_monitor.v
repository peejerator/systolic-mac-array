`timescale 1ns / 1ps
// ---------------------------------------------------------------------
//  tb_activity_monitor
//
//  Stimulates the activity monitor with patterns that exercise:
//    1. Power-on state (FULL)
//    2. FULL -> HALF transition after IDLE_TO_HALF idle cycles
//    3. HALF -> SLEEP transition after IDLE_TO_SLEEP total idle cycles
//    4. Fast wake: valid=1 from SLEEP snaps back to FULL
//    5. Counter saturation (stays in SLEEP indefinitely)
//    6. Short idle gaps (< threshold) do NOT trigger a mode drop
//
//  Uses small thresholds (IDLE_TO_HALF=4, IDLE_TO_SLEEP=16) so the
//  full timeline fits in a readable trace.
// ---------------------------------------------------------------------
module tb_activity_monitor;

    localparam IDLE_TO_HALF  = 4;
    localparam IDLE_TO_SLEEP = 16;

    localparam [1:0] MODE_FULL  = 2'b00;
    localparam [1:0] MODE_HALF  = 2'b01;
    localparam [1:0] MODE_SLEEP = 2'b10;

    reg clk, rst_n, valid;
    wire [1:0] mode;

    activity_monitor #(
        .IDLE_TO_HALF  (IDLE_TO_HALF),
        .IDLE_TO_SLEEP (IDLE_TO_SLEEP)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .valid (valid),
        .mode  (mode)
    );

    always #5 clk = ~clk;

    integer errors;

    // Convenience: advance N cycles with a given valid value, then
    // check mode matches expected. Uses task-local blocking to keep
    // the trace readable.
    task idle_for;
        input integer n_cycles;
        integer i;
        begin
            for (i = 0; i < n_cycles; i = i + 1) begin
                valid = 1'b0;
                @(posedge clk); #1;
            end
        end
    endtask

    task pulse_valid;
        input integer n_cycles;
        integer i;
        begin
            for (i = 0; i < n_cycles; i = i + 1) begin
                valid = 1'b1;
                @(posedge clk); #1;
            end
        end
    endtask

    task check_mode;
        input [1:0] expected;
        input [255:0] label;
        begin
            if (mode !== expected) begin
                $error("%0s: mode=%b, expected %b (at time %0t)",
                       label, mode, expected, $time);
                errors = errors + 1;
            end else begin
                $display("  OK  %0s: mode=%b", label, mode);
            end
        end
    endtask

    initial begin
        clk = 0; rst_n = 0; valid = 0;
        errors = 0;

        // Release reset
        #20 rst_n = 1;
        @(posedge clk); #1;

        // 1. Power-on: should be in FULL with idle counter = 0
        check_mode(MODE_FULL, "after reset");

        // 2. Drive some valid activity - stays in FULL
        pulse_valid(5);
        check_mode(MODE_FULL, "during activity");

        // 3. Go idle. After IDLE_TO_HALF-1 cycles we should still be
        //    in FULL (counter reaches IDLE_TO_HALF-1).
        idle_for(IDLE_TO_HALF - 1);
        check_mode(MODE_FULL, "just below HALF threshold");

        // 4. One more idle cycle -> counter = IDLE_TO_HALF -> HALF
        idle_for(1);
        check_mode(MODE_HALF, "at HALF threshold");

        // 5. Keep idling. After IDLE_TO_SLEEP - IDLE_TO_HALF - 1
        //    more cycles, counter = IDLE_TO_SLEEP - 1 -> still HALF.
        idle_for(IDLE_TO_SLEEP - IDLE_TO_HALF - 1);
        check_mode(MODE_HALF, "just below SLEEP threshold");

        // 6. One more idle cycle -> SLEEP
        idle_for(1);
        check_mode(MODE_SLEEP, "at SLEEP threshold");

        // 7. Stay idle for many cycles - should remain SLEEP (saturation)
        idle_for(100);
        check_mode(MODE_SLEEP, "SLEEP saturates, no wrap");

        // 8. Fast wake: single valid=1 cycle from SLEEP -> FULL
        pulse_valid(1);
        check_mode(MODE_FULL, "fast wake from SLEEP");

        // 9. Small idle gap (< threshold) keeps us in FULL
        idle_for(IDLE_TO_HALF - 2);
        check_mode(MODE_FULL, "short idle gap, stays FULL");

        // 10. One valid cycle resets the counter
        pulse_valid(1);
        idle_for(IDLE_TO_HALF - 1);
        check_mode(MODE_FULL, "counter reset on valid pulse");

        // 11. Cross HALF again, then wake mid-HALF with valid
        idle_for(1);
        check_mode(MODE_HALF, "back to HALF");
        pulse_valid(1);
        check_mode(MODE_FULL, "wake from HALF");

        if (errors == 0) $display("==== TEST PASSED ====");
        else             $display("==== TEST FAILED (%0d errors) ====", errors);

        $finish;
    end

endmodule
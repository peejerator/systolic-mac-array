`timescale 1ns / 1ps
// ------------------------------------------------------------
// activity_monitor
//
// This just watches valid and picks a simple power mode.
//
// Modes:
//   00 = FULL  -> run every cycle
//   01 = HALF  -> run every other cycle
//   10 = SLEEP -> hold everything
//
// Behavior:
//   valid = 1  -> jump to FULL right away
//   idle long enough -> FULL to HALF to SLEEP
//
// We use one saturating idle counter and decode mode from it.
// Counter resets any cycle valid is high.
// ------------------------------------------------------------
module activity_monitor #(
    parameter IDLE_TO_HALF  = 16,   // idle cycles before HALF
    parameter IDLE_TO_SLEEP = 64    // idle cycles before SLEEP
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       valid,        // same valid signal going to the array

    output wire [1:0] mode          // 00=FULL, 01=HALF, 10=SLEEP
);

    // Local mode encoding (should match the controller file)
    localparam [1:0] MODE_FULL  = 2'b00;
    localparam [1:0] MODE_HALF  = 2'b01;
    localparam [1:0] MODE_SLEEP = 2'b10;

    // Width so counter can reach IDLE_TO_SLEEP safely
    localparam CNT_W = (IDLE_TO_SLEEP < 2) ? 1 : $clog2(IDLE_TO_SLEEP + 1);

    reg [CNT_W-1:0] idle_cnt;

    // Saturating idle counter
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idle_cnt <= {CNT_W{1'b0}};
        end
        else if (valid) begin
            idle_cnt <= {CNT_W{1'b0}};
        end
        else if (idle_cnt < IDLE_TO_SLEEP[CNT_W-1:0]) begin
            idle_cnt <= idle_cnt + 1'b1;
        end
        // else hold at max
    end

    // Decode mode from idle counter value
    assign mode = (idle_cnt >= IDLE_TO_SLEEP[CNT_W-1:0]) ? MODE_SLEEP :
                  (idle_cnt >= IDLE_TO_HALF[CNT_W-1:0])  ? MODE_HALF  :
                                                            MODE_FULL;

endmodule
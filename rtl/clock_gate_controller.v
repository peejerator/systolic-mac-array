`timescale 1ns / 1ps
// ------------------------------------------------------------
// clock_gate_controller
//
// This block combines:
//   1) mode from activity monitor
//   2) per-PE active mask from wavefront tracker
//
// Then it creates the final enables and ready/valid behavior.
//
// Quick summary:
//   FULL  -> run normally
//   HALF  -> only go on alternating cycles
//   SLEEP -> stall everything
// ------------------------------------------------------------
module clock_gate_controller #(
    parameter ROWS = 4,
    parameter COLS = 4
)(
    input  wire                          clk,
    input  wire                          rst_n,
    input  wire                          clr,

    // Power mode from activity monitor
    input  wire [1:0]                    mode,

    // Per-PE activity mask from wavefront tracker
    input  wire [ROWS*COLS-1:0]          pe_active,

    // Caller's streaming inputs
    input  wire                          valid_in,
    input  wire                          last_in,

    // Array control outputs
    output wire                          valid_out,
    output wire                          last_out,
    output wire                          array_en,
    output wire [ROWS*COLS-1:0]          pe_en_mask,

    // Backpressure to caller
    output wire                          ready
);

    // Mode encoding (same as activity_monitor)
    localparam [1:0] MODE_FULL  = 2'b00;
    localparam [1:0] MODE_HALF  = 2'b01;
    localparam [1:0] MODE_SLEEP = 2'b10;

    // Toggle bit used for HALF mode (go / pause / go / pause ...)
    reg throttle_phase;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            throttle_phase <= 1'b0;
        else if (clr)
            throttle_phase <= 1'b0;
        else
            throttle_phase <= ~throttle_phase;
    end

    // One signal that says if array should advance this cycle
    wire go_this_cycle =
        (mode == MODE_FULL)  ? 1'b1 :
        (mode == MODE_HALF)  ? throttle_phase :
        /* SLEEP or unknown */ 1'b0;

    assign array_en  = go_this_cycle;
    assign ready     = go_this_cycle;
    assign valid_out = valid_in & go_this_cycle;
    assign last_out  = last_in  & go_this_cycle;

    // Mask each PE with go_this_cycle so all PEs pause in HALF/SLEEP
    assign pe_en_mask = pe_active & {(ROWS*COLS){go_this_cycle}};

endmodule
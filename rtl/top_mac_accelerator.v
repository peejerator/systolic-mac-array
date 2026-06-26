`timescale 1ns / 1ps
// ------------------------------------------------------------
// top_mac_accelerator
//
// Top wrapper that connects monitor + tracker + controller + array.
//
// Useful control switches:
//   mode_override_en: force FULL/HALF/SLEEP manually
//   power_modes_en:   disable all power gating (baseline mode)
// ------------------------------------------------------------
module top_mac_accelerator #(
    parameter ROWS          = 3,
    parameter COLS          = 3,
    parameter DATA_WIDTH    = 8,
    parameter ACC_WIDTH     = 32,
    parameter IDLE_TO_HALF  = 16,
    parameter IDLE_TO_SLEEP = 64
)(
    input  wire                                     clk,
    input  wire                                     rst_n,
    input  wire                                     clr,

    // Control signals for power-mode experiments
    input  wire                                     power_modes_en,
    input  wire                                     mode_override_en,
    input  wire [1:0]                               mode_override_val,

    // Streaming input side
    input  wire                                     valid_in,
    input  wire                                     last_in,
    input  wire signed [ROWS*DATA_WIDTH-1:0]        a_col,
    input  wire signed [COLS*DATA_WIDTH-1:0]        b_row,

    output wire                                     ready,
    output wire                                     done,
    output wire signed [ROWS*COLS*ACC_WIDTH-1:0]    acc,

    // Exposed mode for testbench stats
    output wire [1:0]                               mode_observed
);

    // Auto mode from activity monitor
    wire [1:0] auto_mode;
    activity_monitor #(
        .IDLE_TO_HALF  (IDLE_TO_HALF),
        .IDLE_TO_SLEEP (IDLE_TO_SLEEP)
    ) u_monitor (
        .clk   (clk),
        .rst_n (rst_n),
        .valid (valid_in),
        .mode  (auto_mode)
    );

    // Pick mode: baseline forces FULL, override beats auto
    wire [1:0] effective_mode =
        (~power_modes_en)     ? 2'b00 :
        (mode_override_en)    ? mode_override_val :
                                auto_mode;

    assign mode_observed = effective_mode;

    // Tracker output mask
    wire [ROWS*COLS-1:0] pe_active;
    wire                 tracker_array_en;  // connected below

    wavefront_tracker #(
        .ROWS (ROWS),
        .COLS (COLS)
    ) u_tracker (
        .clk       (clk),
        .rst_n     (rst_n),
        .clr       (clr),
        .array_en  (tracker_array_en),
        .valid     (valid_in),
        .pe_active (pe_active)
    );

    // Controller outputs that drive the array
    wire                  ctrl_valid, ctrl_last;
    wire                  ctrl_array_en;
    wire [ROWS*COLS-1:0]  ctrl_mask;

    clock_gate_controller #(
        .ROWS (ROWS),
        .COLS (COLS)
    ) u_ctrl (
        .clk        (clk),
        .rst_n      (rst_n),
        .clr        (clr),
        .mode       (effective_mode),
        .pe_active  (pe_active),
        .valid_in   (valid_in),
        .last_in    (last_in),
        .valid_out  (ctrl_valid),
        .last_out   (ctrl_last),
        .array_en   (ctrl_array_en),
        .pe_en_mask (ctrl_mask),
        .ready      (ready)
    );

    // Baseline mode: ignore controller and force everything enabled
    wire                 final_array_en = power_modes_en ? ctrl_array_en : 1'b1;
    wire [ROWS*COLS-1:0] final_mask     = power_modes_en ? ctrl_mask :
                                                           {(ROWS*COLS){1'b1}};

    // Keep tracker aligned with actual array stalls/runs
    assign tracker_array_en = final_array_en;

    // Main array instance
    systolic_array_streaming #(
        .ROWS       (ROWS),
        .COLS       (COLS),
        .DATA_WIDTH (DATA_WIDTH),
        .ACC_WIDTH  (ACC_WIDTH)
    ) u_array (
        .clk        (clk),
        .rst_n      (rst_n),
        .clr        (clr),
        .array_en   (final_array_en),
        .valid      (ctrl_valid),
        .last       (ctrl_last),
        .a_col      (a_col),
        .b_row      (b_row),
        .pe_en_mask (final_mask),
        .done       (done),
        .acc        (acc)
    );

endmodule
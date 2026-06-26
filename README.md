# Power-Aware Systolic MAC Array — Xilinx Zynq UltraScale+

A fully synthesizable 3×3 output-stationary systolic MAC array implemented in Verilog, featuring wavefront clock gating and DVFS-style multi-mode power control. Designed and verified for the Xilinx Zynq UltraScale+ (`xczu7cg-ffvf1517-2-e`) using Vivado 2025.2.

**Results:** Closed timing at 100 MHz (WNS = +6.98 ns) · Up to **10× reduction in switching activity** vs. ungated baseline, validated across 12 post-implementation power scenarios.

---

## Architecture

The design is built as a hierarchy of four cooperating blocks under a single top-level wrapper.

```
top_mac_accelerator
├── activity_monitor         — watches valid; outputs FULL / HALF / SLEEP mode
├── wavefront_tracker        — shadow-pipelines valid to produce per-PE active mask
├── clock_gate_controller    — combines mode + mask into array_en and pe_en_mask
└── systolic_array_streaming
    └── PE (×9)              — gated MAC PE with dual enable (pe_en + v_in)
```

### Power modes

| Mode  | Encoding | Behavior |
|-------|----------|----------|
| FULL  | `2'b00`  | Array runs every cycle |
| HALF  | `2'b01`  | Array runs every other cycle (throttle toggle) |
| SLEEP | `2'b10`  | Array fully stalled |

The `activity_monitor` holds a saturating idle counter. Any cycle `valid` is high resets it to FULL. After `IDLE_TO_HALF` idle cycles the mode drops to HALF; after `IDLE_TO_SLEEP` it drops to SLEEP. `mode_override_en` and `power_modes_en` at the top level let testbenches force any configuration for controlled comparison.

### Wavefront tracker

The `wavefront_tracker` is a shadow valid pipeline that mirrors the skew timing of the systolic array without touching the data path. It outputs `pe_active[ROWS*COLS-1:0]` — one bit per PE, high only when that PE has live data in flight. The `clock_gate_controller` ANDs this mask with the current `go_this_cycle` signal to produce `pe_en_mask`, so idle PEs hold state even in FULL mode.

### PE (MAC.v)

Each `PE` has two enable levels:
- `pe_en` — external gate from the controller; if 0, the entire PE holds
- `v_in` — internal valid; if 1 and `pe_en` is 1, the data path and accumulator update

`v_out` always updates when `pe_en` is high so stale valid bits don't propagate downstream.

`PE_base.v` is the ungated baseline PE used for power comparison — it accumulates every cycle when `en` is high, with no valid checking.

---

## File Structure

```
rtl/
  top_mac_accelerator.v           — top-level wrapper
  activity_monitor.v              — idle counter → power mode FSM
  wavefront_tracker.v             — per-PE active mask (shadow valid pipeline)
  clock_gate_controller.v         — mode + mask → array_en, pe_en_mask, ready
  systolic_array_streaming.v      — streaming systolic array with skew buffers
  systolic_array.v                — non-streaming version
  MAC.v                           — gated PE (module name: PE)
  PE_base.v                       — ungated baseline PE

sim/
  tb_top_mac_accelerator.v        — full benchmark: 3 workloads × 4 configs
  tb_top_mac_accelerator_single.v
  tb_systolic_array_streaming.v
  tb_systolic_array_streaming_gated.v
  tb_systolic_array.v
  tb_activity_monitor.v

constraints/
  top_mac_accelerator.xdc         — 100 MHz clock constraint
```

---

## Project Setup

No `.xpr` is included — create a new project in Vivado 2025.2 and add the files manually:

1. File → Project → New → RTL Project, target part `xczu7cg-ffvf1517-2-e`
2. Add all files from `rtl/` as **Design Sources**
3. Add all files from `sim/` as **Simulation Sources**
4. Add `constraints/top_mac_accelerator.xdc` as a **Constraint**

---

## Simulation

Set the desired testbench as the active top and run, or use the Tcl console:

```tcl
# Full benchmark (3 workloads × 4 configs — steady/bursty/idle × ungated/FULL/HALF/AUTO)
set_property top tb_top_mac_accelerator [get_filesets sim_1]
launch_simulation

# Activity monitor unit test
set_property top tb_activity_monitor [get_filesets sim_1]
launch_simulation
```

The top-level benchmark testbench prints a stats table to the simulation console comparing toggle counts across all 12 configurations.

---

## Synthesis & Implementation

```tcl
# In Vivado Tcl console
launch_runs synth_1
wait_on_run synth_1
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1
```

Target part: `xczu7cg-ffvf1517-2-e` · Clock: 100 MHz (10 ns period) · WNS achieved: +6.98 ns

After implementation, run the Vivado Power Report (`Report Power`) with each of the 12 simulation scenarios from the benchmark testbench to reproduce the switching-activity comparison.

---

## Parameters

All sizing parameters are at the top level and propagate through the hierarchy.

| Parameter      | Default | Description |
|----------------|---------|-------------|
| `ROWS`         | 3       | Array rows |
| `COLS`         | 3       | Array columns |
| `DATA_WIDTH`   | 8       | Signed input width (bits) |
| `ACC_WIDTH`    | 32      | Accumulator width (bits, ≥ 2×DATA_WIDTH) |
| `IDLE_TO_HALF` | 16      | Idle cycles before dropping to HALF mode |
| `IDLE_TO_SLEEP`| 64      | Idle cycles before dropping to SLEEP mode |
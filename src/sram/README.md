# Trimmed SRAM LEF

`RM_IHPSG13_1P_1024x32_c2_bm_bist.lef` is the IHP-Open-PDK LEF
(`ihp-sg13g2/libs.ref/sg13g2_sram/lef`, PDK version `e73adb40`, the one the
ttihp27a GDS action uses) with one change: the 32 Metal4 `OBS` rectangles in
the band `y 39.085-45.205` (between the `VDD!` and `VDDARRAY!` segments of each
bit-cell array column) are cut at the x range of that power column. All 32 are
replaced by 64 pieces. Everything else is unchanged, including the PIN sections
and the other layers.

**Why:** the macro GDS has no Metal4 there. The obstruction only stands in for
the gap between the two pin segments. The power stripe that feeds both segments
runs straight through it. OpenROAD's IR-drop check (LibreLane 3.1.0.dev6 and
later) tests power shapes against every master obstruction, so it reported each
stripe as a short (PSM-0043), then failed (PSM-0069). This was seen in this
repo's GDS run on 2026-12-18 with LibreLane 3.1.0rc1.

**Source:** generated with `trim_sram_lef.py` from
[kdp1965/ihp-um-janestreet-prism](https://github.com/kdp1965/ihp-um-janestreet-prism)
(commit `54916a3a`, Apache-2.0, (c) Ken Pettit), which describes the same issue
and fix.

**Still verified by:** LVS and the precheck's KLayout DRC, which use the real
GDS, and the ExtendPowerStripes log (every stripe on the macro's columns).

If the PDK's SRAM LEF changes, regenerate this file:
`python3 trim_sram_lef.py <pdk lef> src/sram/RM_IHPSG13_1P_1024x32_c2_bm_bist.lef`

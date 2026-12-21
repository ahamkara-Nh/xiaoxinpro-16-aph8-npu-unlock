# Research archive

Everything under `research/` is the **process** that led to the result — kept for
reference and reproducibility of the investigation itself. The final, verified,
reproducible solution lives in [`../solution/`](../solution/) and is documented in
the top-level [`../README.md`](../README.md).

- `notes/` — `REVERSE-NOTES.md` (disassembly-level root-cause account) and
  `v117-result.md` (first successful Linux compute test).
- `firmware-analysis/` — extracted BIOS modules, IFR dumps, ACPI/IVRS tables and
  kernel sources collected during the investigation (Lenovo MDCN/MKCN/MLCN,
  GMKtec K4 reference).
- `experiments/`
  - `early/` — the original two-stage scripts (`01_probe.sh`, `02_try_enable.sh`,
    `smn_lib.sh`, early `npuinit`).
  - `npuinit-iterations/` — `npuinit-v8` … `npuinit-v116` (v117 is final:
    `../solution/linux/npuinit`).
  - `build-scripts/` — initrd builders for the iterations above (paths updated
    to the current layout; outputs still land in the local `build/` scratch dir).
  - `efi-iterations/` — earlier EFI enabler version (v12); the sequence table it
    introduced is final in `../solution/windows/efi-enabler/sequence.h`.
  - `tests/` — host-side unit/mock tests for the iteration scripts.
  - `host-tools/` — USB-writing helpers used to prepare Live USB media.
- `results/` — run outputs of the early stages (`probe_v3_last.txt`,
  `results-v4-*.txt`, …). The `raw/` subdirectory holds the full per-run logs
  (v8–v117); it is gitignored and kept locally.

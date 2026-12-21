<img src="assets/icon.svg" width="64" height="64" alt="">

# Project Unlock Forbidden Silicon

The NPU (AMD XDNA1, PCI `1022:1502`) on the **Lenovo XiaoXinPro 16 APH8** (model 83AR,
Ryzen 7 7840HS "Phoenix", BIOS MDCN39WW) is physically present but disabled by Lenovo
firmware. The same machine type 83AR is sold internationally (including Europe) as the
**Lenovo IdeaPad Pro 5 16APH8**, running the same MDCN BIOS. **The NPU is now unlocked and
verified working** — in Windows on the stock AMD driver and in Linux via `amdxdna` —
**without flashing the BIOS: no firmware is modified, dumped or reprogrammed at any point.**
The problem is specific to this model (MDCN build); other machines mentioned below served
only as positive controls.

## Result

- **Windows:** after the pre-boot enable (below), the device enumerates as
  `PCI\VEN_1022&DEV_1502` ("NPU Compute Accelerator Device", class ComputerAccelerator),
  binds the stock `kipudrv.inf` driver (32.0.203.240), and reports *Started*.
- **Windows inference:** ONNX Runtime + Vitis AI EP ran RetinaFace face detection on the
  NPU — 353 of 360 operators (98.06%) executed on the IPU, results agreeing with CPU
  (same score anchors, IoU 0.986; photo, blank-input and repeatability checks passed).
  Test harness: [`solution/windows/inference-test/test.py`](solution/windows/inference-test/test.py).
- **Linux:** the same enable sequence in a custom initrd
  ([`solution/linux/npuinit`](solution/linux/npuinit)) brings the device up, the
  `amdxdna` driver completes commands (ERT state=4), and a compute kernel produces correct
  results (addition 64/64, multiply-by-3 and by-7 4096/4096 each — 8256 values verified).
  Details: [`research/notes/v117-result.md`](research/notes/v117-result.md).

The enable is **volatile**: registers are programmed at boot time before the OS loads, so
it must be applied on every boot (the EFI path below does exactly that). **No BIOS flashing
is involved**: the BIOS binary and settings, the Windows boot configuration and the installed
drivers are all left untouched — five SMN register writes at boot time are the entire method.

Boundaries of verification: one machine and memory configuration (register values below are
specific to it); long-duration load, sleep/resume and cold-boot repeatability were not
exhaustively tested. The enabler fails closed — it checks machine identity and every
register's expected pre-value, and aborts without writing if anything differs.

## How to reproduce

**Applicability first:** machine type **83AR** — sold as XiaoXinPro 16 APH8 in China and as
**IdeaPad Pro 5 16APH8** internationally (Lenovo's PSREF/support pages list the IdeaPad
Pro 5 16APH8 as Type 83AR with the same MDCN BIOS family, MDCN39WW). Verification here was
done on the XiaoXinPro-branded unit; the IdeaPad Pro 5 16APH8 is the same hardware and
firmware line. The code verifies SMBIOS strings `83AR` / `MDCN39WW` and exact register
before-values, and refuses to run elsewhere. On other models (14″ APH8/MKCN, GMKtec K4,
ThinkPad T14 Gen 4 AMD) the NPU was never disabled — they were only reference points here.

### The enable sequence (the whole trick)

Five SMN writes, **in this order** — the first three must happen while the IPU function is
still hidden, before the strap bit exposes it (this ordering was the last missing piece):

| # | SMN register | Before | After | Meaning |
|---|---|---|---|---|
| 1 | `0x18e00210` | `0x00000000` | `0x60000000` | IPU IOMMU L1 TOM (from PCI cfg `0x90`) |
| 2 | `0x18e00220` | `0x00000000` | `0x00000008` | IPU IOMMU L1 TOM2 high (from SMN `0x13b10068`) |
| 3 | `0x18e0021c` | `0x00000000` | `0xa0000001` | IPU IOMMU L1 TOM2 low (from SMN `0x13b10064`) |
| 4 | `0x10135200` | `0x00001502` | `0x10001502` | NBIF function-enable strap, bit 28 |
| 5 | `0x1013a008` | `0x0079017f` | `0x0079037f` | interrupt line enable, bit 9 |

SMN access is via PCI `00:00.0` config space (index port `0x60`, data port `0x64`).
Reference implementations: [`solution/windows/efi-enabler/sequence.h`](solution/windows/efi-enabler/sequence.h)
(the table above, verbatim) and the `ipu_limits()` + enable stages of
[`solution/linux/npuinit`](solution/linux/npuinit).

### Windows path (daily use)

1. Build the EFI enabler: [`solution/windows/efi-enabler/build.sh`](solution/windows/efi-enabler/build.sh)
   (needs gnu-efi headers/libs — adjust the paths in the script to your installation;
   it produces `NPU14.EFI`). Sources: [`solution/windows/efi-enabler/main.c`](solution/windows/efi-enabler/main.c),
   sequence table in [`solution/windows/efi-enabler/sequence.h`](solution/windows/efi-enabler/sequence.h).
2. Boot the EFI app (e.g. from the ESP / one-time boot menu). It re-checks the machine,
   applies the five writes with readback verification, confirms `1022:1502` became visible,
   then chain-loads `\EFI\Microsoft\Boot\bootmgfw.efi` itself.
3. Windows loads the stock `kipudrv.inf` driver. Verify with
   [`solution/windows/inference-test/test.py`](solution/windows/inference-test/test.py) (ONNX Runtime + Vitis AI EP).

### Linux path (direct compute test)

1. Build the custom initrd: [`solution/build/build_linux_initrd.py`](solution/build/build_linux_initrd.py) on top of
   [`solution/build/build_initrd.py`](solution/build/build_initrd.py). Inputs (local, not versioned):
   Fedora live-initrd files in `data/bootfiles/` (`initrd.img`, `ents.pkl`, `busybox`),
   `build/pci-v8` (compiled from [`solution/linux/pci-v8.c`](solution/linux/pci-v8.c)) and
   `build/v11/compute116` (compiled from [`solution/linux/kernels/compute116.c`](solution/linux/kernels/compute116.c);
   kernels in [`solution/linux/kernels/`](solution/linux/kernels/)). The verified image's SHA-256 is recorded in
   [`research/notes/v117-result.md`](research/notes/v117-result.md).
2. Boot Fedora Live (kernel ≥ 6.15) with the custom initrd and boot parameter
   `amd_smn_debugfs_enable`. `/npuinit-v117` applies the sequence, rescans PCI bus 65,
   loads `amdxdna`, and runs the compute test.

## Why the NPU was hidden (root cause)

Two deliberate Lenovo modifications in the `AmdNbioPei` module (Insyde H2O BIOS), relative to
upstream openSIL Phoenix:

1. **Unconditional disable in PEI.** Where the 14″ APH8 (MKCN) build reads the hardware
   fuse/strap `0x5d978` bit 20 and disables the IPU only if it is set, the 16″ (MDCN) build
   has that check cut out: an unconditional `mov dl,9; call NbioDisableNbifDevice` clears
   the function-enable strap bit 28 at `0x10135200`. (On this machine bit 20 is 0 — the
   silicon is live; it was never a fuse or hardware issue. Amusingly, the intline bit-9
   write in Lenovo's binary is a no-op due to an upstream bug, so only the strap matters.)
2. **IOMMU never programmed.** The `NbifFunctionIPU` checker is stubbed to always return
   false (`xor al,al`), so the TOM2/TOM3 writes into the IPU IOMMU L1
   (`0x18e00210/1c/20/2c`) that `GnbSetTomPHX` would perform never execute. Simply flipping
   the strap bit (the obvious fix) exposes a device whose IOMMU translation is unprogrammed
   — hence the ordering requirement in the sequence above.
   SMU feature control (message `0x05`, bits for `FEATURE_IPU_DPM` / `FEATURE_DS_IPUCLK`) is
   already in the enabled state on this Phoenix FP8 machine and needs no replay.

Full disassembly-level account: [`research/notes/REVERSE-NOTES.md`](research/notes/REVERSE-NOTES.md).
A firmware-level alternative (NOP the 5-byte disable call at fileoff `0x4c6a` in both
AmdNbioPei copies) exists in theory but is unnecessary and was not used — the volatile
sequence achieves the same result with no BIOS reflashing (no modified firmware image,
no SPI programmer) and was verified end-to-end.

## Repository layout

```
solution/        FINAL RESULT — everything needed to reproduce the unlock:
  windows/efi-enabler/     pre-boot EFI enabler (main.c, sequence.h, build.sh) — start here
  windows/inference-test/  Windows inference test (ONNX Runtime + Vitis AI EP)
  linux/npuinit            final Linux initrd script (full enable + test sequence)
  linux/pci-v8.c           PCI helper source for the initrd build
  linux/kernels/           AIE kernels + compute test used by the Linux path
  build/                   initrd builders for the Linux path
research/        PROCESS ARCHIVE — how the result was found (see research/README.md):
  notes/             REVERSE-NOTES.md (root-cause write-up), v117-result.md (first compute pass)
  firmware-analysis/ extracted BIOS modules, IFR dumps, ACPI/IVRS tables, kernel sources
  experiments/       early probe/enable scripts, npuinit v8–v116 iterations and their
                     builders, earlier EFI version, host tests, USB-writing tools
  results/           run outputs of the early stages (raw per-run logs in raw/, gitignored)
data/, extracted/, build/, tools/   local/downloaded artifacts and external checkouts —
                   not versioned (see .gitignore); external repos used during research:
                   github.com/Tim---/apcbtool, github.com/openSIL/openSIL (branch phoenix_poc)
```

<details>
<summary>Research history (process archive)</summary>

- **v1–v2 (probe):** confirmed SMN access path and baseline strap/fuse values via a custom
  rdinit probe on a Live USB ([`research/experiments/early/01_probe.sh`](research/experiments/early/01_probe.sh),
  [`research/experiments/early/smn_lib.sh`](research/experiments/early/smn_lib.sh)).
- **v3 (strap flip):** setting strap bit 28 + intline bit 9 made the device appear on rescan,
  but the device did not function. Two hypotheses remained: decode not live (latch), or SMU power-gating.
- **v4 (latch test):** hide/show of the ACP/audio function at runtime (`research/results/results-v4-*.txt`)
  proved the strap decode is live in both directions — so the IPU problem was elsewhere.
- **v5 (hypothesis):** disassembly revealed the second Lenovo patch (IOMMU TOM writes
  suppressed by the `NbifFunctionIPU` stub) plus SMU feature-control state
  ([`research/notes/REVERSE-NOTES.md`](research/notes/REVERSE-NOTES.md)).
- **v6–v116 (iterations):** many `npuinit` variants ([`research/experiments/npuinit-iterations/`](research/experiments/npuinit-iterations/),
  [`research/experiments/build-scripts/`](research/experiments/build-scripts/)) replaying TOM writes and toggles in different orders and
  states. The device enumerated but AIE snapshots stayed zero and commands timed out.
- **v117 (breakthrough):** writing the IOMMU limits *while the function is still hidden*,
  before setting the strap bit, made Linux compute pass (see Result above).
- **v12–v14 (EFI + Windows):** the same sequence ported to a pre-boot EFI application;
  Windows booted with the NPU present on the stock driver and Vitis AI inference passed
  (`research/results/raw/v14-result.txt` locally; summary in Result above).

</details>

## Environment facts

- Test machine: Lenovo XiaoXinPro 16 APH8 (83AR; internationally IdeaPad Pro 5 16APH8),
  Ryzen 7 7840HS, BIOS MDCN39WW, Secure Boot off, BitLocker absent.
- All enable writes are volatile SMN register programming; a reboot fully rolls back.
  Worst case during research was a hang, cured by holding the power button.
- ACPI in working systems contains only a decorative `Device(IPU_){_ADR=1}` (11 bytes);
  PCI enumeration does not depend on it. IVRS is generated by AGESA at runtime.

## Payoff

The unlocked NPU can be used from Windows (Studio Effects, Vitis AI / ONNX Runtime) and
Linux (`amdxdna`, since kernel 6.14) — the silicon Lenovo hid with two deliberate firmware
changes, undone here by five register writes at boot time.

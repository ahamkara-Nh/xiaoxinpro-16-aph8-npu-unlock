# Runtime experiments — archive and final paths

The result and reproduction steps live in the top-level [`../README.md`](../README.md).
In short: the final enable sequence is five SMN writes (IOMMU limits first, then the
NBIF strap + intline bits), implemented for Windows in [`v14/main.c`](v14/main.c)
(pre-boot EFI app) and for Linux in [`npuinit-v117`](npuinit-v117).

What is in here:

- `v14/`, `v12/sequence.h`, `v13/` — final Windows path (EFI enabler + inference test);
  see the top-level README.
- `npuinit-v117`, `v11/` — final Linux path (initrd script + compute kernels/test).
- `01_probe.sh`, `02_try_enable.sh`, `smn_lib.sh` — the original two-stage experiment
  (read-only probe first, enable only after analysis). Kept as the historical starting
  point; the working sequence evolved well beyond `02_try_enable.sh`.
- `npuinit-v8` … `npuinit-v116` — intermediate iterations from the research process
  (see "Research history" in the top-level README).

Safety properties that carried over to the final implementations: writes are volatile
(a reboot rolls everything back), and the final code refuses to run unless the machine
identity and every register's expected before-value match.

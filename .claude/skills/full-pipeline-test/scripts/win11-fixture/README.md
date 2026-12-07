# Windows 11 dual-boot fixture

A headless QEMU Windows 11 Enterprise (evaluation) machine for testing Ionix beside Windows with
Secure Boot on:

- OVMF Secure Boot firmware with vars that look like a 2026 retail PC (Microsoft PK, KEK 2011 + 2023,
  db with Windows PCA 2011, UEFI CA 2011 and the three 2023 CAs)
- a swtpm TPM 2.0
- BitLocker on `C:` with TPM and recovery-password protectors; hibernation and Fast Startup off
- a 128 GB disk: 100 MB ESP, 16 MB MSR, 70 GB Windows, about 57 GB **unallocated**
- local admin `tester` / `ionix-test`, autologon; no network (`--restrict-net`)

Everything lives in `~/.ionix-vm/sb/` (override with `IONIX_SB_DIR`): `win11-base.qcow2`,
`win11-vars.fd`, `tpm-base/`, `bitlocker-recovery.txt`, and `results/` (the guest's own report:
`bitlocker-status.txt`, `bitlocker-protectors.txt`, `secureboot*.txt`, `msinfo32.txt`, ...).
The disk, vars and TPM state are read-only and must never be booted directly: BitLocker is sealed
to that TPM state, so each run works on copies.

## Start a disposable overlay

```bash
SB=~/.ionix-vm/sb
RUN=$SB/runs/$(date +%H%M%S)   # keep the path short: QMP's socket path is limited to 100 bytes
mkdir -p "$RUN" && cp -r "$SB/tpm-base" "$RUN/tpm" && cp "$SB/win11-vars.fd" "$RUN/efivars.fd"
chmod -R u+w "$RUN"
IONIX_VM_RUNDIR=$RUN python3 .claude/skills/full-pipeline-test/scripts/vmctl.py start \
  --profile windows --secboot --tpm --tpm-state "$RUN/tpm" --restrict-net \
  --backing "$SB/win11-base.qcow2" --disk "$RUN/disk.qcow2" --efivars "$RUN/efivars.fd" \
  --width 1280 --height 800 [--iso ionix.iso]
```

Delete `$RUN` afterwards. To install Ionix beside Windows, attach the Ionix ISO with `--iso` and
install into the unallocated space. Linux must use the same profile devices (SATA disk).

## Rebuild from scratch

`./make-fixture.sh` (stages: `download`, `vars`, `install`, `results`, `verify`, `freeze`). The
install is driven by `autounattend.xml`, and `fixture.ps1` (run at first logon from the `UNATTEND`
disc) turns BitLocker on and writes its report to the `RESULTS` disk.

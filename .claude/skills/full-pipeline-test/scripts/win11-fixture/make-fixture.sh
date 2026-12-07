#!/bin/bash

#################################################
# Ionix Windows 11 dual-boot fixture builder    #
# Secure Boot + swtpm + BitLocker (TPM + recovery) #
#################################################

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VMCTL="$HERE/../vmctl.py"
SB="${IONIX_SB_DIR:-$HOME/.ionix-vm/sb}"
export IONIX_VM_RUNDIR="${IONIX_VM_RUNDIR:-$SB/run}"

ISO_URL="https://go.microsoft.com/fwlink/?LinkId=2382600&clcid=0x409&culture=en-us&country=us"
EVAL_ISO="$SB/win11-eval.iso"
UNATTEND_ISO="$SB/unattend.iso"
RESULTS_IMG="$SB/results.img"
VARS_TEMPLATE="$SB/win11-vars-template.fd"
BASE_DISK="$SB/win11-base.qcow2"
BASE_VARS="$SB/win11-vars.fd"
TPM_BASE="$SB/tpm-base"
RECOVERY_TXT="$SB/bitlocker-recovery.txt"
RESULTS_DIR="$SB/results"
SHOTS_DIR="$SB/shots"
DISK_SIZE="128G"
WIDTH=1280
HEIGHT=800

printf_red() { printf "\e[31m%s\e[0m\n" "$1"; }
printf_green() { printf "\e[32m%s\e[0m\n" "$1"; }

# Run vmctl with the fixture's rundir.
vm() { python3 "$VMCTL" "$@"; }

# Start the fixture VM; extra arguments go straight to `vmctl start`.
vm_start() {
  vm start --profile windows --secboot --tpm --tpm-state "$TPM_BASE" \
    --disk "$BASE_DISK" --efivars "$BASE_VARS" --restrict-net \
    --width "$WIDTH" --height "$HEIGHT" --memory 8G --cpus 4 "$@"
}

# Download the evaluation ISO unless it is already there.
stage_download() {
  mkdir -p "$SB"
  if [[ -s "$EVAL_ISO" ]]; then
    echo "Evaluation ISO already at $EVAL_ISO"
    return 0
  fi
  echo "Downloading the Windows 11 Enterprise evaluation ISO..."
  curl -fL -C - -o "$EVAL_ISO.part" "$ISO_URL" || { printf_red "Download failed. Get the en-US 64-bit ISO from the Evaluation Center and save it as $EVAL_ISO"; return 1; }
  mv "$EVAL_ISO.part" "$EVAL_ISO"
}

# OVMF vars that look like a 2026 retail PC: PK, KEK 2011+2023, db with the five Microsoft CAs, Secure Boot on.
stage_vars() {
  virt-fw-vars -i /usr/share/edk2/x64/OVMF_VARS.4m.fd --enroll-microsoft \
    --microsoft-db all --microsoft-kek all --sb -o "$VARS_TEMPLATE" >/dev/null 2>&1 || return 1
  virt-fw-vars -i "$VARS_TEMPLATE" -p -v 2>&1 | grep -E "^ +subject|^(KEK|PK|db) "
}

# The unattend disc (autounattend.xml + fixture.ps1) and the blank results disk (MBR + one FAT partition, label RESULTS).
stage_isos() {
  rm -f "$UNATTEND_ISO" "$RESULTS_IMG"
  xorriso -as mkisofs -quiet -V UNATTEND -J -r -o "$UNATTEND_ISO" \
    "$HERE/autounattend.xml" "$HERE/fixture.ps1" || return 1
  truncate -s 64M "$RESULTS_IMG"
  echo 'start=2048, type=c' | sfdisk -q "$RESULTS_IMG" || return 1
  mformat -i "$RESULTS_IMG@@1M" -F -T 129024 -v RESULTS :: || return 1
  echo "Built $UNATTEND_ISO and $RESULTS_IMG"
}

# Install Windows unattended. The VM shuts itself down when fixture.ps1 is done.
stage_install() {
  [[ -f "$EVAL_ISO" ]] || { printf_red "Missing $EVAL_ISO. Run: $0 download"; return 1; }
  chmod -R u+w "$BASE_DISK" "$BASE_VARS" "$TPM_BASE" "$RECOVERY_TXT" 2>/dev/null
  rm -rf "$BASE_DISK" "$BASE_VARS" "$TPM_BASE" "$RESULTS_DIR"
  stage_isos || return 1
  cp "$VARS_TEMPLATE" "$BASE_VARS"
  qemu-img create -f qcow2 "$BASE_DISK" "$DISK_SIZE" >/dev/null
  vm_start --iso "$EVAL_ISO" --cdrom2 "$UNATTEND_ISO" --results-disk "$RESULTS_IMG" || return 1
  # "Press any key to boot from CD or DVD..." lasts a few seconds. Keys are sent
  # only in this first window: a later prompt must time out and fall through to the disk.
  for _ in $(seq 1 30); do
    vm key spc >/dev/null 2>&1
    sleep 1
  done
  echo "Installing (up to 90 minutes). Waiting for first logon to ask for the install DVD to go."
  local WAITED=0
  until mtype -i "$RESULTS_IMG@@1M" ::progress.log 2>/dev/null | tr -d '\r\0' | grep -q "install disc to be ejected"; do
    sleep 10
    WAITED=$((WAITED + 10))
    [[ $WAITED -lt 5400 ]] || { printf_red "Windows never reached first logon."; return 1; }
  done
  # BitLocker refuses to start with a bootable disc in the machine.
  vm eject cdrom0 || return 1
  echo "Install DVD ejected; Windows reboots, turns BitLocker on and powers itself off."
  vm wait-off --timeout 3600
}

# Read the results disk back with mtools.
stage_results() {
  rm -rf "$RESULTS_DIR"
  mkdir -p "$RESULTS_DIR"
  mcopy -i "$RESULTS_IMG@@1M" -s -n :: "$RESULTS_DIR/" || return 1
  [[ -f "$RESULTS_DIR/bitlocker-recovery.txt" ]] && tr -d '\r' < "$RESULTS_DIR/bitlocker-recovery.txt" > "$RECOVERY_TXT"
  ls "$RESULTS_DIR"
}

# Boot the installed system twice, screenshot each, and shut it down cleanly. A recovery screen would show in the shots.
stage_verify() {
  mkdir -p "$SHOTS_DIR"
  local N
  for N in 1 2; do
    vm_start || return 1
    sleep 150
    vm shot "$SHOTS_DIR/boot$N.png"
    vm powerdown
    vm wait-off --timeout 300 || return 1
  done
}

# Make the fixture read-only so overlays can use it as a backing file.
stage_freeze() {
  chmod -R a-w "$BASE_DISK" "$BASE_VARS" "$TPM_BASE" "$RECOVERY_TXT"
  ls -la "$BASE_DISK" "$BASE_VARS" "$RECOVERY_TXT"
}

stage_help() {
  cat <<HELP
Usage: make-fixture.sh [stage]
Builds the Windows 11 Secure Boot + TPM + BitLocker fixture under $SB.

  all        every stage below, in order (default)
  download   fetch the evaluation ISO (skipped when it is already there)
  vars       build win11-vars-template.fd and print its certificates
  install    unattended install (wipes any previous fixture)
  results    copy the results disk contents to $RESULTS_DIR
  verify     boot twice, screenshot, clean shutdown
  freeze     make the fixture files read-only
HELP
}

case "${1:-all}" in
  all) stage_download && stage_vars && stage_install && stage_results && stage_verify && stage_freeze ;;
  download) stage_download ;;
  vars) stage_vars ;;
  install) stage_install ;;
  results) stage_results ;;
  verify) stage_verify ;;
  freeze) stage_freeze ;;
  help|-h|--help) stage_help ;;
  *) echo "Command not found: $1"; stage_help; exit 2 ;;
esac

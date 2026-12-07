# Runs twice, as tester (elevated), and lives on the UNATTEND disc.
#   Phase 1: FirstLogonCommands, right after Setup. Platform report, power settings, then waits for
#            the host to eject the install DVD and reboots. BitLocker refuses to bind the TPM to a boot
#            that tried a bootable disc ("events extended after the boot lock event"), so it needs a
#            clean boot without one.
#   Phase 2: a scheduled task at the next logon. BitLocker on C: with a TPM protector and a recovery
#            password, then the status, then shutdown.
# Everything it learns goes to the RESULTS disk, which the host reads back with mtools.
$ErrorActionPreference = "Continue"
$work = "C:\ionix-fixture"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$phase2 = Test-Path "$work\phase1.done"

function Find-Drive($label, $seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    $v = Get-Volume -FileSystemLabel $label -ErrorAction SilentlyContinue | Where-Object DriveLetter | Select-Object -First 1
    if ($v) { return $v.DriveLetter + ":" }
    Start-Sleep -Seconds 3
  }
  return $null
}

$res = Find-Drive "RESULTS" 180
if (-not $res) { shutdown /s /t 5 /f; exit 1 }

function Log($text) { "$(Get-Date -Format s) $text" | Add-Content -Path "$res\progress.log" }
function Out($name, $content) { $content | Out-String -Width 200 | Set-Content -Path "$res\$name" -Encoding ascii }

if (-not $phase2) {
  Log "phase 1, results on $res"
  Copy-Item $PSCommandPath "$work\fixture.ps1" -Force

  # Hibernation off also turns Fast Startup off: a dual-boot machine must not hold NTFS or the ESP half-open.
  powercfg /h off
  # An ACPI power button (QEMU system_powerdown) must be a full shutdown, and the screen must stay on for screenshots.
  powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS PBUTTONACTION 3
  powercfg /change standby-timeout-ac 0
  powercfg /change monitor-timeout-ac 0
  powercfg /setactive SCHEME_CURRENT
  Out "hibernate.txt" (powercfg /a 2>&1)

  # Secure Boot and TPM, as the guest sees them.
  try { Out "secureboot.txt" ("Confirm-SecureBootUEFI = " + (Confirm-SecureBootUEFI)) } catch { Out "secureboot.txt" "Confirm-SecureBootUEFI failed: $_" }
  $certs = foreach ($name in "PK", "KEK", "db") {
    try {
      $bytes = (Get-SecureBootUEFI -Name $name).Bytes
      $text = [Text.Encoding]::ASCII.GetString($bytes)
      $found = [regex]::Matches($text, "(Microsoft|Windows)[A-Za-z0-9 ]{4,60}") | ForEach-Object Value | Sort-Object -Unique
      "== $name ($($bytes.Length) bytes)"
      $found
    } catch { "== $name failed: $_" }
  }
  Out "secureboot-vars.txt" $certs
  Out "tpm.txt" (Get-Tpm | Format-List *)
  Start-Process msinfo32.exe -ArgumentList "/report", "$env:TEMP\msinfo.txt", "/categories", "+systemsummary" -Wait
  if (Test-Path "$env:TEMP\msinfo.txt") { Copy-Item "$env:TEMP\msinfo.txt" "$res\msinfo32.txt" }
  Out "layout.txt" ((Get-Disk | Format-List Number, FriendlyName, Size, PartitionStyle), (Get-Partition | Format-Table DiskNumber, PartitionNumber, DriveLetter, Type, Size, Offset -AutoSize), (reagentc /info 2>&1))
  Out "bcd.txt" (bcdedit /enum all 2>&1)

  $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File $work\fixture.ps1"
  $trigger = New-ScheduledTaskTrigger -AtLogOn -User "tester"
  $principal = New-ScheduledTaskPrincipal -UserId "tester" -LogonType Interactive -RunLevel Highest
  Register-ScheduledTask -TaskName "IonixFixture" -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
  "done" | Set-Content "$work\phase1.done"

  # The host sees this line in progress.log, ejects the install DVD over QMP, and the loop notices.
  $deadline = (Get-Date).AddMinutes(30)
  $installDisc = { Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -eq "CD-ROM" -and $_.FileSystemLabel -like "CENA_*" } }
  if (& $installDisc) { Log "waiting for the install disc to be ejected" }
  while ((& $installDisc) -and ((Get-Date) -lt $deadline)) { Start-Sleep -Seconds 5 }
  Log "no install disc, rebooting for phase 2"
  Write-VolumeCache -DriveLetter $res.Substring(0, 1)
  Start-Sleep -Seconds 3
  Restart-Computer -Force
  exit 0
}

Unregister-ScheduledTask -TaskName "IonixFixture" -Confirm:$false -ErrorAction SilentlyContinue
Log "phase 2, results on $res"

# BitLocker: TPM protector, then used-space-only encryption with a recovery password.
Out "bitlocker-commands.txt" ((manage-bde -protectors -add C: -tpm 2>&1), (manage-bde -on C: -rp -used -s 2>&1))
Log "manage-bde -on issued"

$deadline = (Get-Date).AddMinutes(40)
do {
  Start-Sleep -Seconds 10
  $bl = Get-BitLockerVolume -MountPoint C:
  Log "BitLocker: $($bl.VolumeStatus) $($bl.EncryptionPercentage)% protection=$($bl.ProtectionStatus)"
} while (((Get-Date) -lt $deadline) -and -not ($bl.VolumeStatus -eq "FullyEncrypted" -and $bl.ProtectionStatus -eq "On"))

Out "bitlocker-status.txt" (manage-bde -status C: 2>&1)
Out "bitlocker-protectors.txt" (manage-bde -protectors -get C: 2>&1)
$rp = $bl.KeyProtector | Where-Object KeyProtectorType -eq "RecoveryPassword" | Select-Object -First 1
if ($rp) { Set-Content -Path "$res\bitlocker-recovery.txt" -Value $rp.RecoveryPassword -Encoding ascii }
Out "bitlocker-volume.txt" (Get-BitLockerVolume -MountPoint C: | Format-List *)
Out "secureboot-after.txt" ("Confirm-SecureBootUEFI = " + (Confirm-SecureBootUEFI))
Log "results written"

"done" | Set-Content -Path "$res\DONE" -Encoding ascii
Write-VolumeCache -DriveLetter $res.Substring(0, 1)
Start-Sleep -Seconds 3
shutdown /s /t 5 /f

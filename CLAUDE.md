# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Ionix is a custom Arch Linux distribution built with **archiso**, in two variants. The **desktop** ISO is a live/installer featuring **Hyprland** (Wayland compositor) as its desktop environment and **Calamares** as the graphical installer. The **server** ISO is headless: the same shell, tools and themes, installed from the console, over SSH or unattended by `ionix-server-install` (see "Ionix Server" below). The project is entirely shell scripts, configuration files, and archiso profile definitions — there is no application source code.

## Build Commands

```bash
# Fetch submodules first (as your normal user — build.sh runs as root and won't):
git submodule update --init --recursive

# Native build (Arch Linux only, requires root):
sudo ./build.sh [--variant desktop|server] [--answers FILE]

# Docker build (any Linux with Docker):
./docker-build.sh [--rebuild-image] [--variant desktop|server] [--answers FILE]

# Clean all build artifacts:
./clean.sh

# Test ISO in QEMU (live environment, boots from ISO; newest desktop ISO by default):
./test.sh [out/ionix-server-*.iso]

# Test installed distro in QEMU (boots from disk only):
./test-distro.sh [server]

# Write the built ISO to a USB stick for real hardware:
./flash-usb.sh                      # interactive picker
./flash-usb.sh --list               # just show the disks
./flash-usb.sh --device /dev/sdX --verify
```

`flash-usb.sh` defaults to the newest `out/ionix-*.iso`, refuses the system disk outright, and
requires the target's full device path to be typed back before it writes. It renders its own
progress bar from `dd`'s byte counter (no `pv` dependency) and uses `oflag=direct` so the
percentage tracks bytes actually on the stick rather than bytes parked in the page cache.

**Native build dependencies:**
```bash
sudo pacman -S --needed --noconfirm meson python cmake extra-cmake-modules rust go cargo base-devel git nodejs npm gobject-introspection archiso
sudo python -m pip install meson setuptools
```

Python 3.14 must be installed for `gobject-introspection` compatibility but does not need to be the system default.

There are no automated tests, linters, or CI pipelines. Testing is done manually via QEMU.

## Build Pipeline (build.sh)

1. **Step 1/5** — Stages the profile: `profiles/common/` copied to `staging/<variant>/`, the variant's
   directory laid over it (same path replaces), `packages.x86_64` and `profiledef.sh` concatenated
   common-first instead. `--answers` adds `/etc/ionix/install.conf` (mode 600) here
2. **Step 2/5** — Builds the AUR packages via `aur/build-aur.sh` into `localrepo/`, then the local
   packages listed in that script's `LOCAL_PACKAGES` array (currently `submodules/ionix-quickshell`,
   `system` and `aur/local/shim-signed`) — but only those the staged package list names
3. **Step 3/5** — Copies the local repo to `/tmp/ionix-localrepo` for archiso access
4. **Step 4/5** — Renders the installer's own branding (Calamares logo and welcome hero, desktop
   only) with `rsvg-convert` **into the staged profile** — a build never writes to the source
   tree. The wallpaper, logo and GRUB theme logo are rendered by `system/Makefile` instead
5. **Step 5/5** — Deletes `work/`, then runs `mkarchiso` against the staged profile to produce
   `out/ionix-<date>-x86_64.iso` or `out/ionix-server-<date>-x86_64.iso`

Rebuilding after a change is cheap as long as you **don't run `clean.sh`**: the AUR packages keep
their `.built-*` sentinels in `localrepo/`, and an already-built package is only reinstalled into
the build container when a package after it in `AUR_PACKAGES` still has to be built. `work/` is
the opposite — it must *not* survive, because mkarchiso skips every stage it finds a marker for
there and would ship the previous airootfs. `docker-build.sh` keeps pacman's download cache in the
`ionix-pacman-cache` volume, so the ~1300 ISO packages are downloaded once, not per build.

## Architecture

### Directory Layout

- **`system/`** — Ionix's own files as packages, laid out as installed: `base/` →
  `ionix-base-git` (fish and the skel shell config, the styler and every theme,
  `ionix-console-theme`, `ionix-migrate`, the GRUB theme), `desktop/` → `ionix-desktop-git`
  (Hyprland's system config, the desktop's scripts and skel, the wallpaper), `server/` →
  `ionix-server-git` (`ionix-server-firstboot`). See "Ionix system packages" below and
  `system/README.md`
  - `etc/ionix/variant` (`desktop`/`server`, in the variant package) says which one a machine
    was installed from; `patch-os.sh` reads it, defaulting to desktop
- **`profiles/`** — the archiso profile, in layers `build.sh` merges. Its `airootfs/` holds only
  what is not the same file on every installed system: live-medium, installer, per-machine, and
  files another package owns
  - `common/` — both variants: `ionix-post-install` (base), archiso's live units and hooks,
    shared syslinux files, `pacman.conf`, `bootstrap_packages`, and the first half of
    `packages.x86_64`/`profiledef.sh`
  - `desktop/` — Calamares, `post-install.d/10-desktop`, liveuser, `/etc/default/grub`,
    greetd's config, `linux` boot entries
  - `server/` — `ionix-server-install`, kmscon.conf, sshd/networkd live setup,
    `post-install.d/10-server`, `linux-lts` boot entries (with serial-console ones)
  - in each: `airootfs/` (root filesystem overlay), `packages.x86_64`, `profiledef.sh`
    (`file_permissions+=(...)` in a variant), `efiboot/`/`grub/`/`syslinux/` where they differ
- **`aur/`** — AUR package build infrastructure; `build-aur.sh` builds packages in dependency order with sentinel files to skip already-built packages
- **`submodules/`** — in-repo sources built into the local pacman repo
  - `ionix-quickshell/` — the desktop shell (QML/Quickshell). Built from the working tree by
    `build-aur.sh`'s `LOCAL_PACKAGES` loop, under the **same package name it is published to the
    AUR as**, `ionix-quickshell-git` (see its `packaging/aur/PKGBUILD`), so the shipped copy is
    upgradable with `yay -Syu`
- **`assets/`** — the installer's SVG branding (Calamares welcome hero), converted to PNG at build
  time; the wallpaper and logo SVGs are in `system/assets/`
- **`includes/`** — Pre-built package cache (calamares)

### Key Architectural Patterns

**Local AUR repository:** AUR packages are pre-built into a local pacman repo (`localrepo/`) that is injected into `pacman.conf` as the `[ionix]` repo, avoiding AUR helpers during the ISO build.

**Local packages:** entries in `build-aur.sh`'s `LOCAL_PACKAGES` are built from directories in this repo instead of being cloned from the AUR. They are copied into a scratch dir first (makepkg must never write into a git checkout) and are **always rebuilt** — the sentinel-marker skip used for AUR packages would otherwise hide your own edits. Any previous artifact is deleted first, because the final `repo-add` globs the directory and two versions would make the database entry depend on glob ordering; the names to delete are read back out of each PKGBUILD, since a local package need not build under its directory name.

**Local packages that are also AUR packages:** `ionix-quickshell` builds as `ionix-quickshell-git`
(and `system/` as `ionix-{base,desktop,server}-git`, below), the same name it is published under on the AUR. Since `ionix-post-install` strips the `[ionix]` repo from the installed system, pacman then treats it as a foreign package and `yay -Syu` upgrades it from the AUR normally. This only works while the version *scheme* matches on both sides: `build-aur.sh` writes `r<count>.<shorthash>` of the submodule commit into `.pkgver` in the scratch dir (the copy has no `.git` for a `pkgver()` to read), using the same formula as the submodule's `packaging/aur/aur-publish.sh`. Change one, change the other.

**Ionix system packages:** an installed system keeps up with this repository through pacman.
Everything of Ionix's own that every installed system should have is in `system/`, built into
`ionix-base-git` + `ionix-desktop-git`/`ionix-server-git` (one split package) and installed on the
ISO like any other package. `system/PKGBUILD` builds from the working tree for the ISO;
`system/packaging/aur/PKGBUILD` is the same recipe fetching `system/` from the public GitHub repo,
published by `aur-publish.sh`. Their version is `r<count>.<hash>` of the commits touching
`system/` only, so an ISO-only change is not an upgrade — the formula is in both PKGBUILDs,
`aur-publish.sh` and `build-aur.sh`. Nothing is installed under `/usr/local` (the admin's): scripts are in
`/usr/bin`, data in `/usr/share/ionix`. Rules that follow from pacman, all checked:

- every regular file under `/etc` goes into `backup=()` (computed in `_etc_backup`). An edited one is
  kept and the new one written as `.pacnew` — also on a first install over an unowned copy, which
  is how `patch-os.sh` adopts a system installed before the packages existed (`--overwrite` for
  exactly the packaged paths, then a diff walk over the `.pacnew`s);
- a file another package owns (`/etc/default/grub`, `/etc/greetd/config.toml`, `/etc/locale.gen`)
  or one written per machine (`kmscon.conf`) cannot be packaged — it stays in the airootfs, and
  an update that must change it is a migration;
- changes that are not files are **migrations**, `NNN-name` executables run once by
  `ionix-migrate`: `migrations/system/` from a pacman hook after every ionix-base install or
  upgrade or any package that ships one (an ISO build runs them all too, on a fresh root, so each
  must be a no-op there; a migration that needs a package's files ships in that package, like
  ionix-desktop's `002-greeter-keyboard`),
  `migrations/user/` at login (fish's `ionix.fish` and the desktop's `init.sh`). `001-usr-local-to-usr`
  moves an older install's `/usr/local` copies aside to `/var/lib/ionix/pre-package/`, copying
  back any theme Ionix does not ship (hand-made, or since dropped, like `macix`) into
  `/usr/share/ionix/styler/themes`, the only place the picker and `ionixtheme` look;
- `ionix-migrate system` also keeps `/usr/local/share/ionix/<name>` linked to
  `/usr/share/ionix/<name>`, on every system including fresh ones: user homes (theme symlinks,
  crontabs) and the shell's `Config.qml`/`LockMedia.qml`/`ionix-greeter` still name the old path;
- GRUB's copy in `/boot/grub/themes/ionix` is refreshed by the `ionix-grub-theme` pacman hook,
  only where that directory already exists.

**Layered profile:** a file belongs in `common/` only if *both* ISOs want it as is; anything a
variant would override goes in each variant instead (`loader.conf`, `etc/default/grub`,
`hostname`, `motd`, `passwd`…), so `common/` never quietly carries desktop values. The same goes
for `system/base` against `system/desktop`/`server`, which are separate packages and so must
never ship the same path. The skel `config.fish` is in base; the desktop's tty1 `uwsm start`,
keyring `SSH_AUTH_SOCK` (which would break agent forwarding on a server), `TERMINAL` and `BROWSER`
live in the desktop's `skel/.config/fish/conf.d/ionix-desktop.fish`, which conf.d runs before
config.fish as before.

**Layered Hyprland config:** System defaults live in `system/desktop/etc/hypr/hyprland.lua`, user config in `system/desktop/etc/skel/.config/hypr/hyprland.lua` which loads the system config with `dofile`, then allows user overrides.
The keyboard layout is never hardcoded: `system_keyboard()` in hyprland.lua reads
`/etc/X11/xorg.conf.d/00-keyboard.conf` (Calamares' keyboard page writes it, `localectl
set-x11-keymap` changes it) at config load, falling back to `/etc/vconsole.conf`'s `KEYMAP`, then
`us` — so the live medium is `us`. Hyprland's Lua has `io`; verified with `hyprctl eval`.

**Post-install is a base plus hooks.** `ionix-post-install` (common) does what turning any copy of
the live medium into an installed system takes: live-artefact cleanup, each kernel in
`/usr/lib/modules/*/pkgbase` copied to `/boot` with a standard preset, then every executable in
`/usr/local/share/ionix/post-install.d/` in name order, then **one** `mkinitcpio -P` (so a hook
may edit `mkinitcpio.conf` — the desktop's NVIDIA `MODULES`, the server's `HOOKS`), the keyring,
sudoers. Hooks get the installer's `IONIX_*` environment and `NEWUSER`. It also copies the GRUB
theme from `/usr/share/ionix/grub-theme` to `/boot/grub/themes/ionix`: mkarchiso deletes
everything under the image's `/boot` (`_cleanup_pacstrap_dir`), so a theme kept in
`airootfs/boot/` never reached an installed system and GRUB quietly fell back to its plain menu.

**Installer flow:** Calamares runs its module sequence, ending with `ionix-post-install` (via shellprocess), whose `10-desktop` hook configures the installed desktop: login mode, keyring PAM, theme/bar, `[multilib]`, services, NVIDIA and fingerprint-reader detection. Then shellprocess runs `ionix-secureboot prepare` and `ionix-grub-install` (see "Secure Boot" below) and `ionix-extras` installs whatever the Software page selected.

**Secure Boot is shim → GRUB → kernel, signed with a key made per machine.** `ionix-secureboot prepare`
(both installers, in the target chroot) runs `sbctl create-keys`; the ISO has no keys, or every
install would trust the same one. `ionix-grub-install` (both installers, and the pacman hook on a
GRUB/shim upgrade) lays out `EFI/Ionix/{shimx64,mmx64,grubx64}.efi`, one NVRAM entry "Ionix" → shim,
the same chain in `EFI/BOOT` only when that path is free or provably ours, `grub-mkconfig`, and
signs GRUB and `/boot/vmlinuz-*` with the db key. Turning SB on is `sudo ionix-secureboot enroll`:
**keys** (default; Setup Mode, `sbctl enroll-keys --microsoft`, our PK/KEK/db next to Microsoft's
2011+2023 KEK and db) or **`--mok`** (firmware untouched, `mokutil --import` of the db cert,
confirmed in MokManager). `/etc/ionix/secureboot` records the mode and ESP. Mode, BitLocker volumes,
db, dbx and signatures: `ionix-secureboot status`. Proven in QEMU (OVMF secboot + Microsoft keys
from `virt-fw-vars`), each finding below the hard way:

- **shim is always in front, also in own-keys mode.** GRUB 2.16 under SB verifies kernels and fonts
  through shim_lock; built with `--disable-shim-lock` (the Arch wiki's sbctl recipe) it refuses every
  kernel: "verification requested but nobody cares: /boot/vmlinuz-linux". shim checks the firmware's
  db as well as MokList, so keys mode needs no MOK. With SB off shim simply starts GRUB.
- **Every module grub.cfg insmods is built into grubx64.efi** (`GRUB_MODULES`): under lockdown GRUB
  loads nothing from `/boot/grub`. After `grub-mkconfig`, `check_insmods` warns about any name that
  this platform has but the image lacks (closed over `moddep.lst`). Fonts from disk are refused
  ("prohibited by secure boot policy" on `loadfont unicode`); the Ionix theme still renders.
  `grub-mkconfig` sets `gfxmode` only inside `if loadfont`, so under SB GRUB stays in the firmware's
  mode, 800x600 on the test VMs. The theme's `boot_menu` box must hold the dual-boot menu there:
  at 38% only 3 rows fitted and "Windows" was scrolled out of sight (now 48%, 5 rows).
- **GRUB's SBAT `grub` generation is the build-time level**, read from grub-mkimage's warning, not
  Arch's `sbat.csv` (`grub,4` for 2.16, built at 6). shim 16.1's "latest" policy revokes `grub,5`
  and below; a GRUB labelled `grub,4` got "Verification failed: (0x1A) Security Violation" in the
  test, ours boots. A `grub.ionix,1` vendor line is added.
- `sbctl enroll-keys` needs `chattr -i` on the efivarfs key variables first; it leaves dbx alone.
  A firmware "delete all keys" empties dbx and nothing restores it, so docs ask for PK-only
  Setup Mode and `status` warns about an empty dbx.
- **sbctl's own `zz-sbctl.hook` re-signs everything in its list.** A path that once held GRUB and
  now holds shim (`EFI/BOOT/BOOTX64.EFI`) had our signature appended to shim, which then no longer
  matched the recorded hash. `sign` therefore removes from sbctl's list every ESP file that is not
  one of its targets; shim and MokManager keep only Microsoft's signatures.
- **"Ours" for `EFI/BOOT/BOOTX64.EFI`**: missing, the hash recorded in
  `/var/lib/ionix/secureboot/fallback.sha256`, identical to our loader or to shim, or signed by
  this machine's key. Anything else (Windows' copy of its boot manager) is left alone.
  "Signed by this machine's key" cannot be `sbverify --cert db.pem` alone: that passes **any**
  Microsoft-signed file, whatever certificate it is given, and the first install beside Windows
  replaced Windows' `EFI/BOOT` copy with shim that way. Our cert's subject must also be among the
  signers in `sbverify --list` (for sbctl's self-signed keys sbverify does tell keys apart).
- **Windows is never chainloaded.** That would add GRUB's signer to PCR7 and BitLocker would ask
  for its recovery key. `/etc/grub.d/35_ionix-windows` writes one "Windows" entry running GRUB 2.16's
  own `bootnext NNNN` (module `efibootnext`, built in) + `reboot`, so Windows starts from the
  firmware as if picked in its boot menu. Upstream's `31_efi_bootnext` lists *every* firmware entry
  as "(EFI BootNext)" unless os-prober filters them, so `/etc/default/grub` sets
  `GRUB_DISABLE_BOOTNEXT=true`, and 35 only writes its entry when that is set. The Boot#### number is
  fixed at `grub-mkconfig`; `status` flags a stale one. `ionix-secureboot reboot-windows` does the same
  from Linux with `efibootmgr --bootnext`.
- **Never leave a machine without a way in.** The ESP must be a mounted vfat (`findmnt --mountpoint`),
  not a directory an unmounted ESP left on `/`. The NVRAM entry is created *before* the old one is
  deleted, only entries on this ESP's PARTUUID are touched (another Ionix on another disk keeps its
  own), and the new entry takes the old one's place in BootOrder. `prune_sbctl_db` only drops paths
  under `EFI/Ionix`, an `EFI/BOOT` we own, and vanished kernels: users track other loaders with sbctl.
  Every nested call gets `--esp`. The MOK password goes to mokutil on stdin (`--password-stdin`),
  never on argv. `sbctl create-keys`/`sign` work without efivars, so BIOS server installs are fine.
- Under `set -o pipefail`, `cmd | grep -q` fails when grep exits first and SIGPIPEs `cmd` (mokutil's
  MokList check read "no" though the key was enrolled). Capture output first; use `sed -n 1p`, not `head`.
- To test without an ISO build: boot the server ISO with an `IONIXCFG` FAT disk holding
  `ionix-install.conf` with `SSH_KEY=`, pacstrap a target, run the two installer commands in
  `arch-chroot`, then flip `SecureBootEnable`/delete `PK` in the vars file offline with
  `virt-fw-vars --inplace` (the firmware-menu steps). MokManager is driven with QMP keys.

**The installer's look lives in `etc/calamares/branding/ionix/`.** `stylesheet.qss` styles every
page Calamares draws in C++; the sidebar and the button bar are QML (`calamares-sidebar.qml`,
`calamares-navigation.qml`, selected by `sidebar: qml`/`navigation: qml` in `branding.desc`); the
install slideshow is `show.qml` (slideshow API 2 — it must `import calamares.slideshow`, without
which the whole file fails and the page is blank). The welcome hero `welcome.png` is rendered from
`assets/calamares-welcome.svg` at build time. Things verified in a live VM:

- **Two pages are Ionix's own**: *Personalize* (theme, bar position) and *Software* (optional
  bundles). Both are instances of the stock `notesqml` module (`instances:` in `settings.conf`,
  configs `modules/ionix-*.conf`) loading `ionix-personalize.qml`/`ionix-software.qml` from the
  branding dir. They hand their choices on through GlobalStorage (`import io.calamares.core` →
  `Global.insert`) as `ionixTheme`, `ionixBar`, `ionixAutologin` and `ionixExtras`, which
  `shellprocess.conf` expands as `${gs[key]}`. A `${gs[key]}` whose key is missing fails the
  command, so each page writes all its keys as soon as it is created.
- **`GlobalStorage` emits `changed()` while holding its own lock.** Touching `Global` from a
  handler on that signal deadlocks the whole installer at startup — defer with `Qt.callLater`.
- **A QML page cannot be transparent**: Calamares clears it to white. The pages paint `#150d20`,
  the same flat colour as `#mainApp` in the stylesheet; a gradient on either shows the page's inset
  rectangle as a box.
- `users.conf` needs `displayAutologin: true`, or the "log in automatically" box is never shown.
  Ionix autologins on tty1 regardless and opens the session behind `ionix-lock`, so that lock *is*
  the password prompt; ticking the box makes `ionix-post-install` drop
  `/etc/ionix/skip-session-lock`, which `init.sh` checks. The users page only sets `autoLoginUser`
  when ticked, so the Personalize page mirrors it into the always-present `ionixAutologin`.
- The chosen theme is only queued (`~/.config/ionix/pending-theme`): `ionixtheme` needs a session,
  so `ionix-first-login` applies it. The bar position is written straight into the shell's
  `settings.json`.
- Hyprland floats the window (`io.calamares.calamares` rule in `hyprland.lua`) at `windowSize`.
- A `modules/welcome.conf` must exist: without one Calamares falls back to its bundled *example*,
  with joke requirement checks (`snark`, `slow-true`) and a KDE donate button.
  The same goes for every module in `settings.conf`: `initcpiocfg`'s example adds a hook named
  `bogus`. Give each module its own file under `modules/`.
- **Full-disk encryption** ("Encrypt system" on the partition page) puts `/boot` inside the LUKS
  root — only the ESP is separate — so GRUB itself unlocks the disk. That takes four stock modules
  in the exec sequence: `luksbootkeyfile` (adds `/crypto_keyfile.bin` so the passphrase is asked
  once, by GRUB, not again by the initramfs), `luksopenswaphookcfg`, `initcpiocfg` (busybox
  `encrypt` hook — `useSystemdHook: false`, because `grubcfg` writes `cryptdevice=`, which
  `sd-encrypt` ignores) and `grubcfg`, which must run **before** `shellprocess` so
  `GRUB_ENABLE_CRYPTODISK=y` is set when `grub-install` runs, and whose `kernel_params` must repeat
  Ionix's own (`quiet loglevel=3`). `partition.conf` pins `luksGeneration: luks1`: GRUB
  cannot open LUKS2's default argon2. `ionix-post-install` builds the images with `mkinitcpio -P`
  only after deleting archiso's `mkinitcpio.conf.d` override, which is what lets these hooks apply.
- archiso's `journald.conf.d/volatile-storage.conf` rides along into the target with the rest of
  the squashfs; `ionix-post-install` deletes it, or an installed system loses every log on reboot.
- `etc/locale.gen` must stay glibc's **full** commented list: `localecfg` enables the chosen
  locales by uncommenting their lines, so archiso's one-line file meant nothing but `en_US` was
  ever generated and every program on the installed system logged "Locale not supported by C library".
- `mount.conf`'s `options` must be YAML lists (`[ bind ]`). A bare `bind` is split into
  `-o b,i,n,d`, the bind mount of `/dev` fails silently, and anything that needs a device inside
  the target — `luksbootkeyfile` did — fails with it.
- `umount` must stay the last exec module. Without it the target is left mounted after "All
  done" with its final writes still cached; powering off there (rather than pressing Restart)
  leaves ext4 files such as `/boot/grub/grub.cfg` zero-length, and the machine boots to a bare
  `grub>` prompt. Found by force-quitting the test VM right after an install.
- If Calamares is killed after an install, its target stays mounted and the LUKS volume open; the
  partition page then offers only manual partitioning. `umount -R /tmp/calamares-root-*` and
  `cryptsetup close` it before retrying.

To iterate on these files without rebuilding, copy them into a running live ISO's `/etc/calamares`
and restart `ionix-install` — but the scripts the install runs (`ionix-post-install`, its hooks,
the packaged ones) only reach an *installed* system through a rebuilt ISO, because `unpackfs`
copies the squashfs, not the running root.

**Optional software is not on the ISO.** The gaming stack (Steam, Lutris, Wine,
ProtonUp-Qt…), OBS Studio and Tabby are bundles in `/usr/bin/ionix-extras`, which owns their
package lists. Repo packages go through `pacman -Syu` (never `-Sy`: the disk is as old as the ISO);
AUR ones through `yay` as the new user with a temporary pacman-only sudoers rule. It never fails
the install: anything it could not do (offline, a failed build) goes to
`/var/lib/ionix/extras-pending`, `ionix-first-login` says so, and `sudo ionix-extras install` retries.
The bundle ids in `ionix-software.qml` must match the script. GNOME support was dropped (2026.09): no
bundle, no boot entry, no session branch in fish. What stays is what GTK apps under Hyprland read —
`gnome-keyring`, `gnome-themes-extra` (Adwaita-dark) and the `org.gnome.desktop.interface` keys that
`ionix-first-login` loads from `/usr/share/ionix/gtk-defaults.dconf`.

**Fingerprint support is per-machine, decided at install time.** `fprintd` ships on every ISO but is
inert until something asks for it — it is `Type=dbus` with no `[Install]` section, so it is activated
on demand and *cannot* be `systemctl enable`d; don't add it to the service list in `ionix-post-install`.
What varies per machine is only the PAM wiring, which `ionix-post-install` adds via
`ionix-fingerprint enable` when `ionix-fingerprint detect` finds a sensor. Unlike the NVIDIA branch
next to it, the package is **not** removed when detection fails, so a USB reader plugged in later is
one `sudo ionix-fingerprint enable` away.

`ionix-fingerprint` never hardcodes a device list. It matches sysfs against the two tables libfprint
itself installs — `/usr/lib/udev/hwdb.d/60-autosuspend-libfprint-2.hwdb` (426 USB ids, generated by
libfprint's own `fprint-list-udev-hwdb`, with the driver named in the comment above each stanza) and
`/usr/lib/udev/rules.d/70-libfprint-2.rules` (the ACPI-enumerated ElanTech SPI sensors). That is why
detection works inside the installer chroot with no D-Bus and no running fprintd, and why the
supported list stays correct across libfprint updates without this repo changing.

The two auth surfaces are configured by different mechanisms, on purpose:

- **sudo and polkit** go through `pam_fprintd`, inserted as a marker-delimited `auth sufficient`
  block above the existing stack. These are service *names*, not paths: libpam resolves
  `/etc/pam.d/<svc>` before `/usr/lib/pam.d/<svc>`, and modern polkit ships only the vendor copy
  under `/usr/lib`, which pacman owns — so `enable` seeds an `/etc` override from it, and `disable`
  deletes that override again when removing the block would leave a byte-identical copy (otherwise
  the service silently stops tracking its package's updates). `pam_fprintd` only ever sends
  `PAM_TEXT_INFO`, never a dismissable prompt, so there is no way to skip ahead to typing a
  password — hence `timeout=10` rather than the 30-second default.
- **hyprlock** does *not* use PAM for this. It drives fprintd over D-Bus itself
  (`auth:fingerprint` in `/etc/hypr/hyprlock.conf`), so password and finger race each other and the
  text field stays live while a finger is scanned. That is why it is enabled unconditionally for
  every machine: with no reader, `GetDefaultDevice` fails, hyprlock logs a warning and carries on.
  The `ready_message`/`present_message` reach the screen only through `$FPRINTPROMPT`, which
  `placeholder_text` **appends** to the password prompt rather than replacing it — the variable
  resolves to an empty string until a scan actually starts, so a machine without a sensor shows
  exactly what it showed before. hyprlock is now only the **fallback** locker (see below).
- **ionix-lock** gets the same race a third way: two `PamContext`s run side by side, one on
  `lock/pam/password`, one on `lock/pam/fingerprint` (`pam_fprintd`). With no reader or no enrolled
  finger the fingerprint one fails with `PAM_AUTHINFO_UNAVAIL` *without prompting*, and never having
  prompted is how the lock decides there is no reader and stops retrying — so the hint never shows.

**The lock screen is a second Quickshell entry point, run as its own process.**
`submodules/ionix-quickshell/ionix/lock.qml` sits next to `shell.qml`, so `qs.config` resolves to
the shell's own Config/Theme and the lock wears the live theme, but `bin/ionix-lock` starts it with
`qs -p <path>/lock.qml` so a bar crash or hot-reload can never unlock the session. Everything it uses
lives in `ionix/lock/` (`qs.lock`); `lock.qml` must never touch `Notifications` — there is one
notification server per session and it is the bar's. `Player` and `SystemInfo` are safe to run twice.
Things verified the hard way (in a nested Hyprland, `Hyprland -c <conf>` from inside a session):

- `ionix-lock` treats *"the compositor confirmed the lock"* as the only success signal: `lock.qml`
  writes `locked` to `$XDG_RUNTIME_DIR/ionix-lock.state` on `WlSessionLock.secure`. No `locked`
  within 8 s, or the process dying while locked, and it `exec`s **hyprlock** — which can only take
  over a dead lock because `misc.allow_session_lock_restore = true` in `hyprland.lua`. A QML load
  error makes `qs` exit 255, which is caught the same way. `flock` on `ionix-lock.lock` makes a second
  invocation a no-op.
- `Qt.quit()`/`Qt.exit()` have no receiver under Quickshell. `lock.qml` releases the lock and then
  SIGTERMs its own `Quickshell.processId`; the script reads `unlocked` from the state file for the
  exit status.
- The PAM stacks are read in place via `PamContext.configDirectory`, never installed to
  `/etc/pam.d`. The password stack is `pam_unix` alone, not `include login` — that pulls in
  `pam_faillock`, and three typos at a lock screen would lock you out of your own desktop. A PAM
  *error* (as opposed to a failed match) fires `error()` **and then** `completed()`; count it once.
- `ShapePath` in Qt 6.11 has no `strokeGradient`; the avatar ring is an odd-even-filled annulus with
  a `ConicalGradient` fill. A property named `playing` on a `Video` subclass collides with Video's
  own member.
- The background comes from `awww query` per output name (re-read every `interval` so the wallpaper
  cron carries through a long lock). awww's socket is per `WAYLAND_DISPLAY`, so in a nested test
  session it answers nothing and every output borrows the first known picture.
- The video is behind a `Loader` on its own file, so a missing QtMultimedia costs only the video.
  The ISO ships `qt6-multimedia-ffmpeg`; without a backend nothing decodes.

**The login greeter is the lock screen with a username field, run under cage by greetd.**
`ionix-login-mode greeter|autologin|locked` picks how an *installed* machine starts (the live ISO
always autologins as `liveuser`): `greeter` enables `greetd` (`/etc/greetd/config.toml` runs
`ionix-greeter-cage`: `cage -s -- ionix-greeter` with `XKB_DEFAULT_*` set from the system keyboard,
the same files hyprland.lua reads, because cage ignores everything else and types US), `autologin` and `locked` are the tty1 autologin flows, without and with
the session-start `ionix-lock`. `ionix-post-install` picks `autologin` when the users page box is
ticked and `greeter` otherwise. Modes are recorded in `/etc/ionix/login-mode`; `skip-session-lock` stays
what `init.sh` reads. GRUB has a single "Ionix" entry and the kernel
command line no longer carries `ionix.desktop=`; choosing a session is meant to move into the greeter.

- `greeter.qml` (third entry point, next to `shell.qml`/`lock.qml`) hosts `lock/LockView.qml` — the
  body of the old `LockSurface`, now a plain Item — in one ordinary `FloatingWindow`: cage has no
  ext-session-lock and shows one window. `LockSurface` is now a thin `WlSessionLockSurface` around it.
- Greeter behaviour is `LockState.greeter` (`IONIX_GREETER=1`, set by `bin/ionix-greeter`). Password
  checking moves to greetd in `lock/GreeterBackend.qml`, **loaded through a `Loader` only there** so
  the lock still works on a Quickshell built without `Quickshell.Services.Greetd`. It opens a greetd
  session as soon as a username exists (not at Enter), so `pam_fprintd` in `/etc/pam.d/greetd`
  (`ionix-fingerprint enable` wires it) listens immediately; the password prompt is answered once Enter
  has been pressed. Cost: with a sensor and an enrolled finger, a password typed during the 10 s
  fingerprint window waits for it to time out. Editing the username cancels the session and opens
  another (debounced).
- **Quickshell's `Greetd` (0.3.1) pairs greetd's replies by its current state, not by request.** Every
  `cancel_session` — including the one it sends itself after a wrong password — gets a `success`
  reply, and if a new session is already `Authenticating` when it lands, that is read as "password
  accepted": `readyToLaunch` fires, and the next stray `success` even reads as "session launched",
  so the greeter quits with nobody logged in. A wrong password logged "in" this way until
  `GreeterBackend` learned to open sessions only after a `settle` delay, to believe `readyToLaunch`
  only if the session answered its prompt or saw a fingerprint message, and never to call `Greetd`
  from inside its own signals (it emits `authFailure` before resetting itself).
- Under greetd the greeter's stdout is discarded, so `ionix-greeter` sends it to the journal with
  greetd debug on: `journalctl -t ionix-greeter` (add `-b -1` for a previous boot).
- Keys go to the password buffer by default; the username `TextInput` takes them only while
  `LockState.usernameEditing` (click it, or Tab/Up; Enter/Tab/Down hands back). No screensaver in the greeter.
- `IONIX_GREETER_DRY=1` skips greetd: PAM (`lock/pam/password`, with `PamContext.user`) checks the
  typed user's password and nothing launches. Try it from a session with
  `IONIX_GREETER_DRY=1 IONIX_GREETER_ENTRY=<checkout>/ionix/greeter.qml cage -s -- <checkout>/bin/ionix-greeter`
  (opens as a nested window). `greetd` itself is not needed for that.
- **Last user's look.** The `greeter` account cannot read `/home`, so `bin/ionix-greeter-sync` (run by
  `init.sh`, `ionix-wallpaper`, `ionix-cycle-wallpaper` and `ionixtheme`; a no-op without the greeter)
  copies the user's shell config/theme/settings JSON, `current-theme`, avatar, the `awww query`
  wallpapers and any `lock.background` image/video/slideshow into
  `/var/lib/ionix-greeter/users/<name>/home` — world-readable, paths rewritten. `users/` is sticky
  1777 (`etc/tmpfiles.d/ionix-greeter.conf`) so each user writes only their own directory. On success
  the greeter writes `/var/lib/ionix-greeter/last-user`; `ionix-greeter` points `HOME` at that copy, so
  Config, Theme and `LockMedia` (which reads `wallpapers.json` instead of asking awww) need no changes.
- `greetd.service` `Conflicts=` getty@tty1; enabling it with `--force` is deliberate (another display manager may hold
  `display-manager.service`).

**Screen sharing asks the shell's own picker.** xdg-desktop-portal-hyprland runs `custom_picker_binary` from
`~/.config/hypr/xdph.conf` (the only place it looks; skel ships it, and the user migration `003-share-picker`, which ships in the shell's
package next to the picker, rewrites the old `hyprland-preview-share-picker` line the ISO never even installed) and blocks until it exits.
`submodules/ionix-quickshell/bin/ionix-share-picker` runs `ionix/picker.qml`, a fourth entry point, as its own
`qs -p` process. The contract, read from xdph 1.4's `ScreencopyShared.cpp` and verified in the rig through a
real portal `Start`:

- In: `--allow-token` (pre-ticks *Remember*), `XDPH_WINDOW_SHARING_LIST` =
  `handle[HC>]class[HT>]title[HE>]address[HA>]` per window, where `handle` is what a window answer must name and
  `address` is Hyprland's window address **in decimal** (0 without a mapping). The rest of xdph's environment is
  inherited (`setenv` on top, then `execvp`).
- Out: one stdout line, `[SELECTION]<r?>/screen:NAME`, `…/window:HANDLE` or `…/region:NAME@x,y,w,h` (logical px
  from that output's corner), ending in exactly one newline: xdph `pop_back()`s the screen name. Anything else is a
  refusal. QML writes the line to `IONIX_PICKER_OUT` and the wrapper prints it, so Quickshell's logging can never
  reach stdout; that goes to `journalctl -t ionix-share-picker`. A picker that never answers (no qs, QML error,
  killed) falls back to the stock `hyprland-share-picker`; a 10-minute timeout counts as a refusal.

Traps found in the rig: the dialog must not map until its own monitor's card has a frame (`live: false`, taken
before the overlay shows), or the preview is the picker inside the picker; tab switches hide the screen cards
rather than rebuild them, which would retake that still. A `PanelWindow` mask set back to `null` keeps the old
empty region, so no pointer or key ever arrives: switch between two explicit `Region`s. Quickshell's
`Hyprland.focusedMonitor` starts on the first monitor until an event corrects it, so the wrapper passes
`hyprctl activeworkspace`'s monitor as `IONIX_PICKER_MONITOR`. Every dim stays under the `ionix-.*` blur rule's
`ignore_alpha` (0.2) or the whole screen blurs. Test it in the rig with a fake list and the checkout's wrapper
(it finds `../ionix/picker.qml` next to itself), or end to end by starting `pipewire` (no WirePlumber, which would
take the real audio devices) and `xdg-desktop-portal(-hyprland)` inside the rig's bus.

**The calendar is a daemon plus two files, never HTTP in QML.** `submodules/ionix-quickshell/bin/ionix-calendar`
(stdlib-only Python, no msal) is spawned by `services/Calendar.qml` as a child of the shell whenever
`calendar.provider` is not `none` (default `local`), takes commands on stdin (`sync`, `reload`,
`login`, `cancel`, `logout`, and `create`/`update`/`delete` with a JSON payload) and dies on stdin
EOF. The local calendar (`$XDG_DATA_HOME/ionix/calendar/local.json`, simple daily/weekly/monthly/
yearly repeats expanded on wall-clock time) is always present; a remote provider such as Outlook is
layered on top of it, never instead of it, and `phase` in `state.json` describes only the remote.
Events carry `source` and `editable`; the popout's editor opens only on the latter. It writes `state.json` (phase, account, device-code
sign-in, errors) and `events.json` (one provider-neutral event schema) under
`$XDG_STATE_HOME/ionix/quickshell/calendar/`, announcing each write on stdout so the shell re-reads
without trusting inotify on a directory that may not exist yet. The popout, the clock pill's
"next meeting" and the reminders all read those files; a new provider is a `Provider` subclass in
the daemon plus one entry in the settings picker. Outlook goes through Microsoft Graph with the
device-code flow (the tenant's app registration must allow public client flows, and `Calendars.Read`
is not user-consentable in most tenants — an admin grants it once). Tokens go to the keyring via
`secret-tool`, else a 0600 file. Reminders are sent from the shell with `notify-send --action`
(hence `libnotify` in `packages.x86_64`): the shell is the notification server, so the toast lands
in its own centre and the blocked `notify-send` printing `join` is the cue to open the link.

**The idle lock is hypridle, driven by a setting.** `idle.enabled` (default on) and `idle.minutes`
(default 10) are the "Lock screen" rows on the settings page. `services/Idle.qml` calls
`bin/ionix-idle on <MINUTES>` or `off` on every shell start and on any change, which writes hypridle's
config and enables or disables `hypridle.service`, so the setting is what decides and no skel link or
migration is needed. All of this lives in the shell's package, since it needs `ionix-lock` too.

- hypridle cannot change its timeout while running, so a changed value restarts the unit. An unchanged one
  only `start`s it, so a shell restart under a running lock changes nothing.
- The config goes in `~/.local/state/ionix/idle/hypr/`, which the unit's drop-in
  (`hypridle.service.d/ionix.conf`) adds as `XDG_CONFIG_DIRS`. hypridle searches `~/.config/hypr` first, so a
  `hypridle.conf` of the user's own wins, and the Idle time row then says so and locks.
- `lock_cmd` must stay `systemd-run --user --scope`: stopping a unit kills its cgroup, and a lock screen
  inside it would die and leave the session on the compositor's crashed-lock page.
- The drop-in's `ConditionPathExists=!/run/archiso` keeps it off the live medium, whose user has no
  password and whose install outlasts any timeout. To test in a live VM, delete that line first.
- Suspending does not lock; only idling does. Nothing here turns the screens off.
- **The lock dims, the shell does not.** `idle.dim` (default on), `idle.dimAfter` (seconds since the last
  input *on the lock*, default 60) and `idle.dimLevel` (0.1) are read by `lock/LockState.qml`, so they apply
  to every lock, `Super+L` included, and never to the greeter. Dimmed, the lock runs `bin/ionix-dim hold
  <level>` as a child `Process` with stdin open: it fades each backlight (`brightnessctl -l -c backlight`,
  floor 1% because some panels switch off at 0) and sets each DDC/CI monitor (`ddcutil`, VCP 0x10) to
  `level` of what it was, then waits. Input or unlock sets `running: false`, which is a SIGTERM; a lock
  that dies closes the pipe, and the EOF restores too. The originals are in
  `$XDG_RUNTIME_DIR/ionix-dim/state`, and `ionix-lock` runs `ionix-dim restore` after the lock process
  and before a hyprlock fallback, which covers a holder killed with it (Quickshell SIGKILLs children
  on exit). The DDC branch runs in its own process group, so a stop kills a write that is forking at that
  moment instead of letting it land after the restore (seen in testing). `ddcutil` is on the desktop ISO
  (its package loads `i2c-dev` and gives the seat its i2c devices); the settings rows say so when
  `ionix-dim status` finds nothing to dim.

**The shortcut list reads Hyprland, not a file of its own.** `Super+F1`, the start menu's keyboard
button, `LogoMenu` or `qs -c ionix ipc call shortcuts toggle` open `osd/ShortcutsOverlay.qml`, and
`services/Shortcuts.qml` runs `hyprctl binds -j` every time, so a changed key or a user's own bind is
simply there. A bind's text is its `description` option, written `"Section: what it does"`, which
`desc()` in `hyprland.lua` builds; the same text on several binds makes one row. Rules:

- A bind with no description is listed under *Other* as `No description (dispatcher)`, because the JSON
  does not say what a Lua bind runs (`arg` is a number). Only an undescribed bind on a bare modifier
  key is hidden: those are the helpers of Super's tap and Alt-Tab's release.
- Only binds outside a submap are listed.
- Hyprland 0.56 reports `keycode: 0` for `code:N` binds in JSON, so the ISO built before 0.57 labels
  the numpad row `Key 0`; 0.57 reports the real code and it reads `Num 0 ... Num 9`.
- Over SSH, `qs -c ionix ipc` says no instance is running until `WAYLAND_DISPLAY` is set: it filters by display.

**Event sounds are a daemon that only exists once there is a sound.** `/usr/bin/ionix-sounds` plays
`~/.config/hypr/sounds/NAME.<ext>` on event NAME; nothing ships in that directory. `ionix-sounds.path`
(`PathExistsGlob`, enabled for everyone by a `graphical-session.target.wants` link in `/usr/lib`, so no
skel link or user migration) starts `ionix-sounds.service` when the first file appears, and every lookup
happens when the event fires. To turn it off, empty the directory and log out; while the path unit
is up, stopping only the service just starts it again. All of this was verified in a live VM:

- Hyprland events are not a list: the name before `>>` in socket2 is looked up as is. The list in the
  script is only what `ionix-sounds list` shows. The same event within 50 ms is dropped, so a burst of
  windows is one sound rather than one loud one.
- **Shutdown, reboot and sleep use a logind delay lock**, so they cover the power menu, the power button
  and a `poweroff` in a terminal alike. `systemd-inhibit` holds it around `sleep infinity`; killing the
  `sleep` releases it, and it is taken again on resume or a cancelled shutdown. logind waits
  `InhibitDelayMaxSec` (5 s): a 9 s sound had the VM off in 6 s. The reboot/poweroff difference comes from
  `PrepareForShutdownWithMetadata`.
- **Logout is `ExecStop`.** The unit is ordered `After=graphical-session.target pipewire.service`, so under
  `uwsm stop` it stops while the compositor and audio are still up. `ExecStop` also runs on a restart or a
  crash, so it plays only when `list-jobs` shows a stop job on the target, and not once a shutdown sound
  has played (`$XDG_RUNTIME_DIR/ionix-sounds/leaving`). `TimeoutStopSec=6` caps it.
- `boot` vs `login` is the kernel's `boot_id` against `~/.local/state/ionix/sounds-boot-id`. A daemon that
  restarts in a session it has greeted stays quiet, as does one the first file started late in a session
  (`hyprland.lock` older than 60 s).
- `lock`/`unlock` come from `bin/ionix-lock`; `init.sh` sets `IONIX_LOCK_SILENT` because its lock is the
  login prompt, not something locking. `notification` comes from `services/Notifications.qml`. Both
  call `ionix-sounds play` and must not care if it is missing, since the shell's AUR package also runs
  off Ionix.
- `pw-play` is tried first and reads what libsndfile does; m4a/aac fall through to `ffplay`. **Don't test
  suspend followed by reboot in QEMU**: the VM comes back to a blank "Display output is not active" with
  or without this feature.

**Project workspaces are a CLI, a Lua function and a label.** `/usr/bin/ionix-project`
(stdlib Python) saves one workspace to `~/.config/ionix/projects/<slug>.json`: per window its class,
how to start it again (the desktop entry's `Exec` matched by `StartupWMClass`/id, else
`/proc/<pid>/cmdline`; a hand-written `"exec"` wins), the cwd of a terminal's shell, floating
geometry, and the tiled windows as a **split tree** (`layout_tree()` finds the guillotine cuts; no
cut, as under master, means `tree: null` and tiling in order). Loading launches everything on the
next free workspace (an empty unlabeled active one counts) with `hl.dsp.exec_cmd(cmd, { workspace
= "N silent", float = true })`, claims new windows by class from `hyprctl clients` (moving any that
an already-running instance opened elsewhere), then calls `ionix_project_apply(spec)` in
`hyprland.lua` through `hyprctl eval`, which rebuilds dwindle's tree in-process the way
`arrange_grid` does. Things read out of Hyprland's source, not guessed:

- every `hl.dsp.window.*` dispatcher takes `window = "address:0x…"`; `move`/`resize` with `x`/`y`
  and no `relative` are absolute (global layout px);
- `hl.dsp.layout("preselect r|d")` fixes the next split's direction *and* puts the new window
  second, whatever the box shape or cursor; `splitratio <r> exact` sets the node's ratio, and the
  split window (first child) gets `r/2` of it;
- `float({ action = "disable" })` re-adds the window with no focal point, so under
  `use_active_for_splits` (default on) the *focused* tiled window is the one divided.

The label is the workspace's Hyprland name (`hl.dsp.workspace.rename`), not state of our own:
`Projects.labelFor(ws)` in the shell is just "`ws.name` unless it is the id", Quickshell updates
the name from the `renameworkspace` event, and the label goes when the workspace does — or, because
Hyprland keeps the workspace you are on alive while empty, when its last window closes or moves away:
`Projects.qml` renames it back to its id on that drop to zero (not on a workspace that was always
empty, since a load labels its workspace before any app has a window). The shell
(`services/Projects.qml`) hides the whole feature unless `ionix-project` is on PATH, since the AUR
package also runs off Ionix. It re-reads `ionix-project list --json` when the start menu opens and
on `qs ipc call projects refresh`, which the CLI sends after every change. Run without a terminal
(from the shell or a bind) the CLI reports through `notify-send`. To try it without Hyprland:
`HYPRCTL=<fake script> PROJECTS_DIR=<dir> ionix-project --dry-run load <name>` prints every dispatch.

A capture only knows a command line, not what the app had open (VS Code's folder, a browser
profile), so each window entry can be tuned: `ionix-project app <name> <n> --exec/--cwd/--class/--remove`,
which the start menu's *Edit apps* page (right-click a project) drives, re-reading
`ionix-project apps <name> --json` on every refresh. `"exec"` is a shell string run as typed —
never prefixed with `exec`, it may be several commands — and saving the workspace over the project
again carries each `exec` over to the first new window of the same class. A changed `--class`
is what the loader then waits for, so a command that opens something else needs both.

**Ionix Link is a daemon on the desktop and a Flutter app on the phone, in one submodule.**
`submodules/ionix-link` builds `ionix-link-git` (the same local-package-that-is-also-an-AUR-package
arrangement as the shell): `bin/ionix-link`, one stdlib-only Python file that is both the daemon and its
CLI, and `systemd/ionix-link.service`, a user unit enabled for new accounts by a skel
`graphical-session.target.wants` link (only new ones, on purpose: an existing account
enables it itself, no migration). The phone app in `app/` is not part of the package or the ISO;
`.pkgexclude` keeps its gigabytes of build output out of `build-aur.sh`'s scratch copy. The wire
contract is the submodule's `PROTOCOL.md`, the layout its `STRUCTURE.md`; both sides are coded against
the former, so change it in the same commit as the code.

- TLS on TCP 47110 with a self-signed certificate the phone pins at pairing (`ionix-link pair` prints a
  QR code with the fingerprint and a one-time token; the no-camera path compares six digits), then an
  HMAC challenge per connection. UDP 47110 answers discovery. Local network only.
- Each feature is a plugin negotiated at connect, and one whose tool is missing is not offered:
  `notifications` (`busctl monitor`, only while a phone is connected), `media` (`playerctl`, `wpctl`),
  `commands` (`~/.config/ionix/link/commands.json` plus lock/power; the phone sends an id, never a
  command line), `clipboard`, `input` (its own Wayland client for `zwlr_virtual_pointer_v1`, `wtype`
  for text), `screen` (`grim` JPEG frames, one per ack), `status`, `theme`.
- **The app wears the desktop's theme.** The `theme` plugin resolves the palette in the shell's order
  (`Theme.qml`'s base values, `~/.config/quickshell/ionix/theme.json`, enabled options, `settings.json`,
  `config.json`), sends the sixteen colour tokens, radii and `flat`, and pushes again when the files
  change. A token added to `Theme.qml` that the app should follow has to be added to the base palette in
  `bin/ionix-link` and to PROTOCOL.md 8.8 too.
- **Phone desktop** (plugin `desktop`, PROTOCOL.md 8.11) gives the phone a monitor of its own: a headless
  output `IONIX-LINK-1` in the running session, sized to the phone's window and scaled so things are
  finger-sized, streamed as 60 fps H.264 (`screen` cap `hires`) and touched through a uinput multitouch
  device mapped to it with `hl.device`. The package ships a udev rule giving the seat user `/dev/uinput`.
  The shell draws a phone layout on any output named `IONIX-LINK-*` instead of the bar
  (`ionix/phone/`: status strip, nav bar, home grid, overview; `qs ipc call phone back|home|overview <output>`),
  and everything that follows the focused monitor asks `Compositor.focusedDesktopName`, so Super and
  Alt+Tab stay on a real monitor while the phone has focus. Verified on a live session:
  - everything goes through `hyprctl eval` (`hl.monitor`, `hl.device`, `hl.workspace_rule` with
    `layout = "monocle"`); the output sits far from every real monitor so the mouse cannot reach it;
  - Hyprland wants whole logical pixels and reports any other scale as a config error on screen, so the
    daemon snaps the scale itself (steps of 1/120) before asking;
  - a new window lands wherever the seat's focus is, which is the desk as soon as the mouse moves, so the
    daemon moves the first tiled window after a touch, and any from a process started right after one;
  - a touch at an unmapped touch device goes to the focused real monitor: a failed mapping destroys the
    device, and `hl.device` rules made by `eval` outlive their output until `hyprctl reload`;
  - `hl.dsp.focus` warps the cursor onto the headless output, where it is stranded. Never use it in a
    test there; a tap gives focus without moving the cursor.
- Test the daemon without touching the session: every path has an `IONIX_LINK_*` override and every
  tool an `IONIX_LINK_BIN_<TOOL>` one; give it its own `XDG_RUNTIME_DIR` with a headless `cage`, or its
  virtual pointer binds to the real compositor. The app's screens render headless on Linux from
  `lib/ui/preview/preview_main.dart`; Flutter is not an ISO build dependency.

**First-login setup:** `ionix-first-login` is a marker-file-based one-time script that runs on first Hyprland session (e.g., clones NvChad config for neovim).

**SVG asset pipeline:** Branding is stored as SVG and converted to PNG at build time: the wallpaper and the GRUB logo by `system/Makefile` (into makepkg's `$srcdir`), the installer's logo and welcome hero by `build.sh` (into the staged profile). Nothing generated is written to the source tree.

### Ionix Server

`profiles/server/` makes a headless ISO (`ionix-server-<date>`, `linux-lts`) with no desktop, no
Calamares and no liveuser: the live medium autologins **root** on tty1 (kmscon, see below), runs
`sshd` (root may log in with a key or, once `passwd` has set one, a password —
`sshd_config.d/10-ionix-live.conf`), systemd-networkd/resolved with archiso releng's `.network`
files, and iwd for Wi-Fi. Boot menus add a serial-console entry (`console=ttyS0,115200 console=tty0`:
the **last** `console=` is `/dev/console`, so the screen keeps the boot log).

**`ionix-server-install`** (`usr/local/bin`, Bash, the repo's CLI conventions: `install` default,
`disks`, `example`, `help`, `version`; exit 2 bad args, 3 bad answers) installs it:

- **Answer file** — `KEY=value`, parsed, never sourced (a password hash contains `$`). Keys and
  defaults are documented in `usr/local/share/ionix/server/install.conf.example`, which is what
  `ionix-server-install example` prints; an unknown key is an error. Interactive runs ask for
  whatever the file left out; `--auto` never asks.
- **Where answers come from** — `--config`, else what `ionix-live-setup.service`
  (`ionix-server-install live-setup`, at boot) found: `/etc/ionix/install.conf` baked in by
  `build.sh --answers`, else `ionix-install.conf` on any filesystem labelled `IONIXCFG`, copied to
  `/run/ionix/install.conf`. live-setup also writes its `SSH_KEY`s to root's `authorized_keys`, and
  with `AUTO_INSTALL=yes` starts the install as its own unit (`ionix-autoinstall`, output on the
  console) so the boot is not held up. That stick is left out of `disks`.
- **Unattended safety** — `--auto` requires `DISK=/dev/disk/by-id/...` (a baked ISO booted on
  another machine finds nothing to erase), waits 15 s, and live-setup skips a disk whose
  `@/etc/ionix/installed-from` equals this medium's `archisosearchuuid`. That guard matters:
  OVMF in QEMU boots the CD again after the reboot despite the new NVRAM entry, and without it the
  install loops. Verified.
- **Layout** — GPT: 1 MiB BIOS boot, 1 GiB ESP (`/boot/efi`), btrfs `ionix` with `@` `/`,
  `@home`, `@snapshots` `/.snapshots`, `@log`, `@pkg` `/var/cache/pacman/pkg`, `@docker`; `/boot`
  lives in `@`, so a snapshot includes its kernel. `genfstab` output has `subvolid=` stripped
  (a rollback replaces ids). GRUB is installed for **both** `i386-pc` and `x86_64-efi` (plus the
  removable `EFI/BOOT/BOOTX64.EFI`), `--no-nvram` when not booted UEFI. Booted both ways in QEMU.
- **Steps** — partition, format, `unsquashfs` the live image (`/run/archiso/copytoram/airootfs.sfs`),
  fstab, `systemd-machine-id-setup --root`, `useradd` + `chpasswd -e`, `ionix-post-install` with
  `IONIX_*` env (and `SNAP_PAC_SKIP=y`, so the keyring refresh in there does not leave pre/post
  snapshots of a half-installed system), GRUB, log to `/var/log/ionix-server-install.log` on the
  target. Command output goes to the log only; the screen gets one line per step.

**`post-install.d/10-server`** writes the answers into the target: hostname/locale/timezone, kmscon
on every VT (`systemctl disable getty@tty1`, delete `/etc/systemd/system/autovt@.service` — systemd's
install script aliased it to getty@ and `enable` refuses to take it over — then `enable kmsconvt@.service`),
`xkb-layout=` in `kmscon.conf` (kmscon takes X layout names; `xkb_from_keymap` strips `-latin1`
and maps `uk`→`gb`), serial console in `/etc/default/grub`, networkd (static: `10-static.network`
matched before the DHCP `20-ethernet.network`; wait-online unmasked with `--any`), sshd
(`PermitRootLogin no`, password logins only if asked or no key given — `passwd -l root`), Docker
(+ docker group), snapper by hand (template copied to `configs/root`, `SNAPPER_CONFIGS="root"`:
`snapper create-config` would make its own nested `.snapshots`), timers, `grub-btrfsd`, and
`HOOKS=(... grub-btrfs-overlayfs)` on the **udev** hook set — that hook is a busybox runscript,
and mkinitcpio now defaults to systemd hooks. It runs `ionixtheme` as the user and
`ionix-console-theme` as root, clones NvChad (best effort), and deletes the installer.

**`ionix-server-firstboot`** (oneshot, `Before=network-pre.target sshd.service`, gated on
`/etc/ionix/firstboot`, disables itself) sets up ufw — deny in, allow SSH and `FIREWALL_ALLOW` —
and takes snapper's "Fresh install" snapshot (`--no-dbus`). ufw is not run in the chroot: it would
load its rules into the *live* kernel. Docker-published ports bypass ufw (Docker's own iptables
chains come first); the example answer file says so.

**The console is kmscon.** `etc/kmscon/kmscon.conf` (server only) sets `font-name=JetBrainsMono
Nerd Font` (needs `fontconfig`, an optdepend), `term=xterm-256color` (kmscon's own default,
`kmscon`, is unknown to most remote hosts), `dpms-timeout=600`, and holds the palette between the
markers `ionix-console-theme` rewrites. Prompt glyphs, powerline arrows and `lsd` icons render —
the kernel console cannot, whatever the font: its bitmap fonts hold at most 512 glyphs. The plain
getty kmscon falls back to (`OnFailure=getty@%i`) uses `ter-v20n` and the fish section's OSC P
palette. On the **live medium** `kmsconvt@` cannot be enabled (it conflicts with `getty@tty1`, which
systemd's own install script enables before the overlay could stop it), so getty@tty1's drop-in
runs `ionix-live-console` instead: kmscon with `login -f root`, falling back to the autologin
agetty if kmscon dies within 5 s. kmscon owning the screen hides kernel console output, so
`root/.config/fish/conf.d/ionix-live.fish` (live only, like the wrapper; 10-server deletes both)
repeats live-setup's messages at login and follows an unattended install with
`journalctl -f -t ionix-server-install` — `-t`, because `-u` also catches useradd/runuser syslog
lines from the chroot. live-setup is ordered `Before=getty@tty1.service` for that.

**Known, not ours:** `linux-lts` 6.18.57+ registers no fixed-feature ACPI power button (no
"Power Button" input device, `/sys/firmware/acpi/interrupts/ff_pwr_btn` stays 0), so QEMU's
`system_powerdown`/IPMI soft-off are ignored until upstream fixes it. Shut a test VM down over SSH.
Also: QEMU's default i440fx machine shows the same symptom on any kernel; test on `-machine q35`.
QEMU no longer takes `serial=` on `-drive`; a by-id name needs `-device virtio-blk-pci,serial=`.

### Desktop Stack

- **Compositor:** Hyprland (Wayland) managed by UWSM
- **Panel:** ionix-quickshell (QML/Quickshell) — bar, popouts and OSD. Started by the
  `ionix-quickshell` systemd **user unit** (pre-enabled via the `/etc/skel` symlink, under
  `graphical-session.target`), not by
  `exec-once`, so a QML runtime error self-heals via `Restart=on-failure`. Anything the shell
  starts for the user (apps, desktop actions, settings tools, `xdg-open`, the power commands) goes
  through `services/Launch.qml`, which wraps it in `systemd-run --user --scope` under the unit:
  systemd stops a unit by killing its whole cgroup, so a plain `execDetached` child — detached or
  not — died with every shell crash or restart. Short-lived helpers the shell waits on stay plain
  `Process`/`execDetached`
- **Panel (fallback):** Waybar is still installed and its themes still ship, but nothing starts it
  automatically. `Ctrl+Super+Shift+B` launches it if the Quickshell bar misbehaves
- **Session services** are user units enabled for every new account by symlinks in
  `etc/skel/.config/systemd/user/graphical-session.target.wants/`: `ionix-quickshell`,
  `ioexplorer-desktop`/`-quick`/`-spotlight` and `hyprpolkitagent`. `ionix-quickshell` used to sit in
  `default.target.wants`: it then started before Hyprland, crashed with no display, and only showed
  because its restart happened to land after the compositor — and a relogin within ~10 s of logout
  (the user manager still alive, `default.target` already reached) never started it at all.
  Graphical ones belong under `graphical-session.target` even when their own `[Install]` says
  `default.target`: under greetd the user manager (and so `default.target`) starts at PAM login,
  before Hyprland exists, and they would crash-loop with no display. `ioexplorer-portal` has no
  `[Install]` — it is D-Bus activated, and only ever asked for because
  `etc/xdg/xdg-desktop-portal/hyprland-portals.conf` names it the FileChooser (its `.portal` file
  still uses `UseIn=`, which xdg-desktop-portal no longer reads).
- **Keyring:** unlocked with the login password by `pam_gnome_keyring` in `/etc/pam.d/greetd`
  (auth + `session … auto_start`) and kept in step by `/etc/pam.d/passwd`; `ionix-post-install` adds
  those lines, because both files belong to packages. The greeter's own session uses
  `etc/pam.d/greetd-greeter` (greetd prefers it over `greetd`), keyring-free — without it the
  `greeter` account tried to start a keyring with no home. Only a *password* login unlocks it:
  autologin and a fingerprint at the greeter leave it locked until first use. The exception is
  `ionix-lock`: its `lock/pam/password` stack runs `pam_gnome_keyring` after `pam_unix`, and the
  module reaches the session's daemon via `$XDG_RUNTIME_DIR/keyring/control`, so a password typed
  at any lock (the `locked` mode's session-start one included) unlocks it. All of these unlock the
  keyring named **`login`** only; a default keyring under any other name keeps prompting.
  In the `locked` mode the session exists before the password does, so `ionix-session-gate`
  (an `ExecStartPost` of uwsm's `wayland-session-waitenv.service`, which `graphical-session.target`
  is ordered after) holds back every session service and autostart app until the session-start
  lock exits: `init.sh` holds a flock on `$XDG_RUNTIME_DIR/hypr/<instance>/ionix-session-lock`
  for as long as the lock runs. Without it, an Electron app asking for a secret at startup
  made gnome-keyring open its own unlock dialog, which **stays open after PAM unlocks the
  keyring**. Cancelling it is no fix either: the app is told the secret is gone, and Chromium then
  makes a new key. The gate never fails (a failed waitenv tears the session down) and goes ahead
  after 30 s if no lock was started. The bar therefore appears just after the unlock, not behind it.
- **Terminal:** ionterm (primary, AUR `ionterm-git`; window class `ionterm`, themed by the styler's
  `ionterm/theme.toml` section, which it hot-reloads), kitty, foot, tabby
- **Shell:** fish + oh-my-posh
- **Login flow:** TTY autologin → fish → auto-starts Hyprland via UWSM

### Important Scripts (`system/*/usr/bin/`, installer ones in `profiles/*/airootfs/usr/local/bin/`)

- `ionix-install` — Launches the Calamares installer
- `ionix-post-install` — Post-installation system configuration (runs inside chroot)
- `ionix-first-login` — One-time user environment setup
- `ionix-share-picker` — (from ionix-quickshell, `/usr/bin`) xdph's screen-share picker (see "Screen
  sharing" above)
- `ionix-lock` — (from ionix-quickshell, `/usr/bin`) the lock screen; `Super+L`, the power menu and
  the session-start lock in `init.sh` all go through it
- `grub-install` — PATH-priority wrapper adding `--no-nvram`, so a plain `grub-install` call
  from inside the Calamares chroot does not fail trying to write EFI NVRAM
- `ionix-grub-install`, `ionix-secureboot` — (base) the Secure Boot-ready GRUB layout and turning
  Secure Boot on (see "Secure Boot" above)
- `ionix-arrange-workspace` — workspace helper
- `ionix-project` — save/load labeled project workspaces (see "Project workspaces" above)
- `ionix-sounds` — plays `~/.config/hypr/sounds/` on desktop events (see "Event sounds" above)
- `ionix-link` — (from ionix-link, `/usr/bin`) phone companion daemon and CLI: `pair`, `devices`,
  `unpair`, `ring` (see "Ionix Link" above)
- `ionix-login-mode` — greeter / autologin / locked; survives onto the installed system
- `ionix-fingerprint` — fingerprint reader support; survives onto the installed system
- `ionix-extras` — installs the optional bundles; survives onto the installed system
- `ionix-migrate` — (base) runs pending migrations: `system` from a pacman hook, `user` at login
- `ionix-console-theme` — (base) copies a theme's `tty/kmscon.conf` palette lines, and only
  those, into `/etc/kmscon/kmscon.conf`; root; a no-op error where kmscon is not set up
- `ionix-server-install`, `ionix-server-firstboot` — the server's installer and first-boot job
  (see "Ionix Server" above)

## Visual Theme

Ionix uses a **deep purple/violet dark** theme consistently across all UI surfaces. When styling any component, use these values.

### Core Palette

| Role | Hex | Usage |
|---|---|---|
| Deepest background | `#0f0a18` | Terminal bg, deepest layers |
| Window background | `#1a1025` | Bar, menus, popover backgrounds |
| Card/button background | `#2d2d3f` | Buttons, cards, input fills |
| Hover | `#3a2d50` | Button/item hover state |
| Border / dim | `#4a3d60` | Borders, dividers, dim text |
| Muted foreground | `#6b5f80` | Dim/secondary text, passive icons |
| Primary text | `#c4b5fd` | Default UI text |
| Bright text | `#e2d9f3` | Headings, input text |
| Accent (mid) | `#9b59b6` | Primary accent, sliders, switches |
| Accent (bright) | `#a855f7` | Active items, highlights |
| Accent (light) | `#c084fc` | Icons, labels, glows |

### Semantic Colors

| Role | Hex |
|---|---|
| Success / green | `#2ecc71` |
| Warning / orange | `#f39c12` |
| Error / red | `#e74c3c` |
| Info / cyan | `#48dbfb` |
| Link / blue-purple | `#7c3aed` |

### Glass / Transparency Convention

UI surfaces that float over the wallpaper (drawers, launchers, overlays) should use semi-transparent backgrounds so the wallpaper shows through. Always pair with an explicit `background-color: transparent` to prevent the GTK theme from painting an opaque layer underneath.

- **Heavy glass** (panels, bars): 80–90% opacity
- **Medium glass** (drawers, launchers): 55–65% opacity
- **Light glass** (tooltips, hover cards): 30–45% opacity

Tint using the deep background colors (`#1a1025` / `#0f0a18`) at the appropriate alpha rather than solid fills.

### Wallpaper-adaptive themes

A theme can have its colours derived from the current wallpaper instead of stating them. It opts in
with `export USE_ADAPTIVE_COLORS=true` in its `install` file; `system/desktop/usr/share/ionix/bin/ionix-adaptive-colors`
then renders its templates against the wallpaper into `~/.config/ionix/adaptive-colors/`, and
`install-default`'s `ionix_theme_file` makes each `ionix_install_<section>` link that instead of the
theme's own file. `ionix-adaptive` is the first such theme; `ionix-adaptive/install` documents every knob.

```
themes/<name>/adaptive/<section>/<file>   # template, tokens below
themes/<name>/<section>/<file>            # MANDATORY static counterpart
```

The static counterpart is not optional: it is what gets installed when there is no wallpaper, no
matugen, or a template that fails to render, and it is what the start menu's theme picker reads for
the preview swatch. Generate it by rendering the template with the base Ionix palette so the two
cannot drift structurally.

Three token forms per slot, because the five consumers want three syntaxes — `{{accent}}` → `#9b59b6`,
`{{accent.raw}}` → `9b59b6` (hyprland's `rgb()`/`rgba()`), `{{accent.rgb}}` → `155,89,182` (GTK CSS).
Alpha belongs in the template (`rgba({{bgDeep.rgb}},0.74)`), not the token. Slots are the eleven
palette roles above plus `accentDeep`, `link`, `shadow`, `green`/`orange`/`red`/`cyan` and `ansi0`–`ansi15`;
a surviving `{{token}}` makes the generator refuse that one file and fall back.

Triggered by `ionix-wallpaper`, `ionix-cycle-wallpaper`, `ionixtheme` and `etc/hypr/scripts/init.sh` —
awww has no hook mechanism. The generator exits 0 silently when the active theme has not opted in, so
those call it unconditionally.

matugen traps, all verified: `--source-color-index 0` is **mandatory** or matugen 4 tries to prompt
for a source colour and hard-fails headless; its `colors.surface*` roles are grey (chroma ~5) and its
`base16` block is a monochrome ramp, so neither is usable — the palette comes from
`palettes.secondary`/`palettes.primary` tones under `-t scheme-content`, which are CIE L\* and so hold
text contrast steady across hues.

### Terminal sections

Four styler sections theme the terminal, and are all the server installs: `fish/theme.fish`
(→ `~/.config/fish/conf.d/ionix-theme.fish`: syntax and pager colours as `set -g`, which shadows
fish's universal defaults; `FZF_DEFAULT_OPTS`; and on `TERM=linux` the 16-slot console palette by
OSC P, clearing once on a login shell because existing cells keep their old background),
`prompt/theme.omp.json` (→ `~/.config/ionix/theme.omp.json`, which the skel `config.fish` prefers
over the stock `ionix.omp.json`), `btop/ionix.theme` (→ `~/.config/btop/themes/ionix-styler.theme`,
`color_theme` set once in `btop.conf`) and `tty/kmscon.conf` (via `ionix-console-theme`: system-wide,
so `sudo -n` or a hint). `/etc/skel` ships the first three as symlinks into the `ionix` theme, so
a new account is themed before anyone runs `ionixtheme`. `bat` is set to `--theme=ansi` in skel
and follows the terminal's palette instead.

Every section of every theme, including `ionix-adaptive`'s templates (static = template rendered
with the base palette), comes from one set of templates; the oh-my-posh one is the stock prompt
with each colour turned into a slot and every Go action written `{{ if`, never `{{if`, because
`ionix-adaptive-colors` refuses a file with anything matching `{{[A-Za-z]` left in it.

`ionixtheme` skips installing a section whose `ionix_available_<section>` (install-default) fails —
`command -v` for the desktop apps, `/etc/kmscon/kmscon.conf` for `tty` — and
`ionix-adaptive-colors`' re-link loop asks the same, so one theme tree serves both variants.

### Flat building blocks, and `winix-experimental`

A theme can do more than recolour. The shell has a set of flat bar modules any theme can list in `modules`,
plus independent design choices in its `theme.json`. `winix-experimental` is one arrangement of them, the
Windows 11 one; `winix` stays a recolour of the stock layout.

- **Modules** (`submodules/ionix-quickshell/ionix/modules`), each hosting the popouts it opens and working on
  all four bar edges under any palette: `StartButton` (for `Launcher`), `SearchBox`, `AppTaskbar` (pinned and running per app,
  `StartState.taskbarPins`; `Taskbar` is the per-window one), `TrayOverflow` (for `Tray`), `StatusCluster` +
  `QuickSettings` (for the indicators), `ClockCluster` + `NotificationCentre` (for `Clock`, `NotificationBell`),
  all on `BarTile`. `Config.isModuleInBar` knows which stands in for which plain one. Nothing in them may name a
  theme or hardcode a colour: a new look is a token.
- **Task View** is standard rather than a block: `TaskViewButton` is in the default bar and `winix`'s lists, opens
  `osd/TaskViewOverlay` (also `Super+Tab`, `qs ipc call taskview toggle`), and `taskView.enabled` hides it. A theme
  that writes its own `modules` must list the button. On a desktop with no windows it offers the saved projects that are not open yet, under any theme
  and only if `Projects.available`; picking one runs `ionix-project load --here`, so it fills that desktop rather than the next free one. The overlay uses `ExclusionMode.Normal`, so it stops at the bar
  on any edge and the button still closes it. A new desktop's number must be free on *every* screen and past this screen's last, because focusing a number that exists elsewhere jumps there. Changing workspace also takes the keyboard from even an exclusive layer, so the overlay lets go and grabs it again after each switch, or Escape reaches the window underneath.
- **Choices a theme makes separately**: `theme.flat` (colour instead of size on hover, neutral fills, thin
  sliders; `Theme.flat`), `theme.flyoutGap` (panels stand off the bar and screen edge), the `subtleHover`,
  `controlFill`, `fieldFill`, `closeHover`, `footerFill`… tokens, `start.layout: "sections"`, `start.align`,
  `lock.layout: "bare"`.
- **`Popout.screenAlign`** (`center`/`right`) places a panel from a horizontal bar on the screen rather than
  under its anchor. It goes through `anchor.rect` with a 1px width, so the rect's edge is the point the panel
  hangs from.
- **Margins of a mapped layer surface do not update.** `theme.json` is read after the bar exists, so a
  bar that started with the defaults' margins kept them. `Bar.qml` remaps itself when its gaps change.
- **Its font**: Winix UI (`system/desktop/usr/share/fonts/winix/`) is Selawik with Fluent System Icons merged
  in on the codepoints `Icons.qml` uses, so every panel gets Fluent glyphs with no shell change. Qt takes
  `font.family` as one name, not a list, which is why it is one merged family. Regenerate with
  `system/assets/winix/build-icon-font.py`. It must not be called Selawik: that is the OFL Reserved Font
  Name, and the merged font is a Modified Version.
- **`winix-experimental` must never ship**: the Windows logo (Start uses the Ionix logo), Segoe UI, Segoe Fluent Icons, Microsoft's
  wallpapers or cursors. Selawik (OFL) and Fluent System Icons (MIT) keep their licences beside the fonts.
  The wallpaper is `system/assets/winix/make-wallpaper.py`'s, rendered by `system/Makefile` into
  ionix-desktop, so the theme's `wallpaper/` only exists where a desktop does.
- **Its `install`**: the wallpaper section backs up `.wallpapers_active` and the GTK section
  moves skel's real `gtk.css` aside, and both restore on the way out. GTK needs direct widget rules as
  well as colours: `GTK_THEME=Adwaita:dark` compiles its palette into literals.
- **hyprbars** is configured by `winix-experimental` (title left, flat glyphs) through the new `ionix_bars.text_align` and `.icons`
  keys, but has not been seen rendered: the plugin's cached build does not load on Hyprland 0.57. It only
  draws round buttons with a fill, so Close has no red hover without changing the plugin.

### The dock and menu bar, and `dockix`

More building blocks of the same kind, any theme can use them. `dockix` is the arrangement that puts them all together: a menu bar along the top and a dock along the bottom.

- **`dock`** (`osd/DockWindow.qml`, off by default, also a switch on the settings page): pinned and running apps on a floating plate on any edge, with the same pins as `AppTaskbar` (both draw `services/AppGroups.qml`). The surface spans the whole edge and never changes size, and an input mask makes all but the plate click through: magnifying must not resize or re-centre a layer surface. Zoom is worked out from where each icon *rests*, or the icons moving under the pointer would feed back into their own size; which name to show comes from the slot really under it. Art is rendered once at full size and scaled, so zoom asks for no new raster. `dock.leading` adds shell items (`appgrid`, `taskview`), `dock.trailing` adds `{ title, icon, glyph, command }` past a divider.
- **`appGrid`** (`osd/AppGridOverlay.qml`, `qs ipc call appgrid toggle`): all apps as pages over the blurred desktop, filtered as you type. `start.opens: "appgrid"` sends the bare Super key here instead of the start menu.
- **Bar modules**: `LogoMenu` (stands in for `Launcher`, hosts the start menu and power panel, so Settings stays reachable), `AppMenu` (the focused app's name and menus), `SearchButton`, `QuickSettingsButton` (for a bar keeping separate status modules; hosts only the detail flyouts no listed module does). `ContextMenu` gained `hint`, `minWidth`, and `grabWindows`, which keeps the bar live under an open menu so hovering across titles can switch. `clock.inline`/`clock.bell`, `lock.cardAlign`/`lock.dateFirst`, and `ionix_bars.buttons_align`/`button_order` are the matching choices.
- **`AppMenu` holds what the shell can do to any window.** A Wayland window publishes no menu of its own, so there is no File/Edit from the app itself: new windows and desktop actions from its `.desktop` file, close, minimize, zoom, fullscreen, float, pin and moving desktops. Don't add entries that do nothing.
- **Minimize is the unnamed special workspace, and `Windows.activate` undoes it**, so every taskbar, dock, preview, Alt+Tab and search route restores under any theme. A named special workspace is a scratchpad and is left alone. `Compositor.restoreWindow` moves and focuses in one `hyprctl eval` chunk: as two separate requests the focus could land first (4 of 12 tries), which opens the special workspace and leaves it open.
- **`TaskPreview`** is shared by `AppTaskbar` and the dock, which passes `edge` and `extraGap`. Its gap goes through `anchor.rect`, because a margin on the far side of the rect does not move the edge an upward panel hangs from. The dock keeps its icons still while thumbnails are up, or the anchor would move under them. It tracks whether they have the pointer, because that can reach them before the dock's own leave delay fires, and the strip between the icons and the thumbnails starts no countdown. Test this by moving the pointer in small steps: a single jump onto a card passes even when a real hand cannot reach it.
- **GTK4's blanket `window` rule paints overlays black.** `GTK_THEME=Adwaita:dark` needs literal colours, but `window { background-color }` also fills ioexplorer's spotlight, start menu, desktop and screenshot windows, which are transparent full-screen surfaces. A theme's `gtk-4.css` must exempt `.spotlight-window`, `.start-menu-window`, `.desktop-window`, `.selector-window`, `.shot-window` and `.shot-indicator-window`, with `window.background.<class>` so it wins.
- **Its font**: Dockix UI (`system/desktop/usr/share/fonts/dockix/`) is Inter (OFL) with Phosphor Icons (MIT) merged in on the codepoints `Icons.qml` uses, by `system/assets/dockix/build-icon-font.py`. A new glyph needs adding to its `MAP`, as `Icons.tune` was.
- **`dockix` must never ship or mention** another vendor's logo, name, fonts, icons, wallpapers or cursors, including in comments and option text. The logo corner, the dock's all-apps item and the lock screen use the Ion logo. The wallpaper is `system/assets/dockix/make-wallpaper.py`'s, rendered by `system/Makefile` into ionix-desktop. Names stay generic: All Apps, Task View, Quick Settings, Dock. `spotlight` in its CSS is ioexplorer's own class name.
- **Trash** is a dock item that calls `org.freedesktop.FileManager1.ShowFolders` on the freedesktop trash folder: `ioexplorer` ignores a path on its command line, and it has no trash view of its own.

### Snowfall, and `christmas`

`christmas` is the stock Ionix layout in pine, holly and gold: a recolour like `winix`, plus a wallpaper and
snow. Its ten sections are `ionix-adaptive/adaptive/*` rendered with a fixed palette (headers rewritten
afterwards), so they stay structurally identical to every other theme; `hyprland/theme.lua` then gets a
three-colour border by hand. Like every theme it also ships the empty `hyprland/theme.conf`, which
`ionixtheme` links regardless. Its wallpaper is `system/assets/christmas/make-wallpaper.py`'s (seeded, so
re-running it reproduces the SVG), rendered by `system/Makefile` into ionix-desktop; the tree's star is the
Ion logo. Its `install` keeps the cycling wallpapers aside the way `dockix` does. It is not on the
installer's Personalize page, being seasonal.

- **Snowfall** is a generic shell block, not part of the theme: `components/Snowfall.qml` (QtQuick.Particles,
  three depths), shown by `osd/SnowWindow.qml` on the bottom layer and by `LockView` behind the card. The
  `snow` config section (`enabled`, `desktop`, `lock`, `amount`, `speed`) has a *Snow* group on the settings
  page, and `Theme.snow` tints it. `christmas` only sets `snow.enabled` as its default and offers a *Blizzard*
  option. About 5% of a core per 1080p screen; paused behind a fullscreen window.
- The layer namespace is `snowfall`, not `ionix-*`: the blur rule would re-blur under every moving flake.
- Inside a particle element, `system: system` binds its own `system` property to itself and nothing draws.
  The system's id is `particles`.
- The flakes are PNGs, rendered from `assets/snow/*.svg` in the submodule: loading an SVG into an
  `ImageParticle` logs `qt.svg.draw: The requested buffer size is too big` on every load.
- In the rig (cage → nested Hyprland 0.57.2, on the Intel GPU), `WAYLAND-1` *did* become a monitor and
  was the one to screenshot; Hyprland 0.57 also opens its "updated" window there on first start.

**Testing without touching the running session.** `HOME`, every `XDG_*_HOME`, a short `XDG_RUNTIME_DIR`
(the 108-byte socket path limit rules out deep paths) and a private `dbus-run-session`, with cage on
`WLR_BACKENDS=headless` hosting a nested Hyprland, then `hyprctl output create headless` for a virtual
monitor. Hyprland alone cannot run headless (aquamarine needs a DRM fd for its allocator) and cannot nest in
cage as is: it binds `xdg_wm_base` v6 and wlroots offers v5, so a small `LD_PRELOAD` lowers that one bind.
On the NVIDIA machine the same preload must also keep GBM off `GBM_BO_USE_LINEAR` and drop the LINEAR
modifier from `gbm_bo_create_with_modifiers2`'s list: NVIDIA's GBM refuses both (every other flag allocates),
so the headless outputs never get a buffer and `grim` hangs. `AQ_NO_MODIFIERS=1` is no fix, since aquamarine
then labels block-linear buffers LINEAR. The nested `WAYLAND-1` output never becomes a monitor there; use
the headless ones. Input needs one long-lived `zwlr_virtual_pointer_v1`; one device per click loses button
events. `wtype` makes a new virtual keyboard per call and its first key is sometimes lost: lead with a
throwaway `-k Shift_L` and send the rest from the same call. Isolating
the environment is not enough, because some commands reach outside it: shim `ionix-greeter-sync` (it writes
`/var/lib/ionix-greeter`, so a test theme becomes the real login screen), `brightnessctl set`, `ionix-lock`,
`pkill`/`killall`, `crontab`, `sudo`, and point `power.*` in the test `config.json` at `true`. Stop it by finding processes whose environ holds the rig's `XDG_RUNTIME_DIR`: `kill`ing cage alone leaves the compositor and its session helpers running. Killing a test `lock.qml` leaves the compositor on its crashed-lock page; `hyprctl eval 'hl.clear_crashed_lockscreen()'` clears it. System-bus
state (Wi-Fi, Bluetooth, power profile) is the real machine's, so don't click those toggles.

### Thunderbird

Themed through `userChrome.css`, which reaches the whole window — `about:3pane` and `about:message`
(folder pane, message list, reading pane) are chrome-privileged and take it. `userContent.css` does
**not** reach them and would restyle every email body instead; don't add one. The theme only
overrides Thunderbird's semantic variables (`--layout-*`, `--selected-item-*`, `--color-surface-*`…),
each with `!important` because a user sheet loses to author sheets otherwise. `ionix_install_thunderbird`
links it as `<profile>/chrome/ionix-theme.css` for every profile in `profiles.ini`, adds one tagged
`@import` to the user's own `userChrome.css` (their rules below it survive switches and win), and sets
`toolkit.legacyUserProfileCustomizations.stylesheets` in a `user.js` marker block. No live reload:
Thunderbird reads it at startup only. Test headless with `xvfb-run` + `GDK_BACKEND=x11` and a scratch
`--profile`. The five theme files are structurally identical, so edit all of them together — and never
write a glob like `--foo-*/bar` inside a CSS comment: the `*/` ends the comment and silently drops the
`:root` block after it.

### Theme options

A theme's `quickshell/theme.json` may declare an `options` array that the start menu's settings page
renders under *Theme options* as switches; each entry's config patch merges just above the theme's
own values and its state is stored per theme in `settings.json`. Only booleans are rendered —
anything genuinely one-of-N belongs in that page's own `settingsGroups` rows instead, where it
applies under every theme rather than only the one that thought to declare it. `bar.position` is the
worked example: a `choices` list on a settings row renders a `Segmented` picker, and because
`settings.json` merges above `theme.json` a theme's own position (winix docks to the bottom) reads as
a default the user's pick then outlives.

**A theme with adaptive colours must put its `options` in the template *and* the static counterpart.**
The generated `theme.json` replaces the static one wholesale, so an option declared only in the
static file disappears the moment a wallpaper is read, and one declared only in the template never
appears without matugen.

## Working with This Repo

- **When adding or changing a keybind, keep the shortcut list right.** Every bind in `hyprland.lua`
  must carry a description (`desc("What it does")`, under the right `section = "..."`), because that is
  the only place its entry in the shortcut menu lives (see "The shortcut list" above). Give binds that
  are one idea the same text, and update the tables under "Keyboard shortcuts" in `README.md`
  and the `hint` in `modules/LogoMenu.qml` if the menu's own key changes.
- When adding new packages: edit `profiles/common/packages.x86_64` (both ISOs) or a variant's. AUR packages must also be added to `aur/build-aur.sh` with correct dependency ordering, and an AUR package another one depends on must be listed too: `build-aur.sh` builds only what the staged list names.
- When changing the desktop shell: edit `submodules/ionix-quickshell/ionix/**`. Iterate without
  rebuilding the ISO — `make -C submodules/ionix-quickshell dev` symlinks the tree into
  `~/.config/quickshell/ionix`, then `qs -c ionix` runs it and **hot-reloads on save**. Errors
  report as `file:line` in the process output; there is no useful static type check, because
  Quickshell's types aren't on a standard `qmllint` import path, so the runtime is the only checker.
  Remove the symlink to go back to the packaged copy at `/etc/xdg/quickshell/ionix`.
- The bar turns. `bar.position` takes `top`/`bottom`/`left`/`right`, and everything downstream reads
  `Config.barVertical` rather than re-testing the string. Rules that took a while to find, all
  verified at runtime: a **`GridLayout` is the only layout type that turns** — leave `rows`/`columns`
  at their `-1` default and `flow` alone decides row versus column — but **do not swap a Layout's
  anchors between axes**, it keeps the stale pair and collapses to a negative size, so `Bar.qml`
  positions its three sections with `x`/`y` instead. A `Grid` positioner is the same trick for
  ordinary content, and its `horizontalItemAlignment`/`verticalItemAlignment` replace the per-child
  `anchors.verticalCenter` a `Row` needed (children of a `Grid` must not anchor at all). A module
  that hides itself does **not** free its slot: the layout sees the `Loader`, which stays visible, so
  `Bar.qml` collapses `Layout.preferredWidth/Height` — never bind the Loader's own `visible` to
  `item.visible`, which reports *effective* visibility and latches off permanently.
- Quickshell API traps worth knowing: `UPowerDevice.percentage`, `WifiNetwork.signalStrength` and
  `BluetoothDevice.battery` are all **0..1 fractions**, not 0..100. Reading a Pipewire node's
  `audio` requires a `PwObjectTracker` covering it, or it stays null. Hyprland here uses the **Lua**
  config parser, so raw `Hyprland.dispatch("workspace 3")` fails to parse — go through
  `services/Compositor.qml`, which quotes the argument when `Hyprland.usingLua`.
- When changing the styler or a theme: `bin/ionixtheme` and `bin/ionix-adaptive-colors` both hardcode
  `/usr/share/ionix`, so to exercise a checkout without installing it, set `IONIX_STYLER_DIR`
  and `IONIX_BIN` at the repo paths (plus `HOME`, `XDG_CONFIG_HOME` and `XDG_CACHE_HOME` at a scratch
  dir — `XDG_CONFIG_HOME` is set on a live Ionix session and will otherwise defeat a fake `HOME`).
- When touching fingerprint support: `ionix-fingerprint` edits `/etc/pam.d/sudo`, which gates sudo,
  so both edit paths are guarded — `enable` refuses to write a file that is not exactly three lines
  longer than the original, and `disable` refuses to write an empty one. Both are idempotent and the
  round trip is byte-identical; keep it that way. Test it without touching your own machine by
  overriding `HWDB`, `SPI_RULES`, `PAM_MODULE`, `PAM_ETC_DIR` and `PAM_VENDOR_DIR` at the top of a
  copy of the script — every path it writes to is one of those.
- When modifying default user config: edit files under `system/<base|desktop>/etc/skel/.config/`.
  Skel only reaches new accounts; a change existing users need is a user migration too.
- When modifying system config: edit files under `system/<layer>/etc/` — or, for a live-medium,
  per-machine or other-package file, `profiles/<layer>/airootfs/etc/`.
- When adding new scripts: add to `system/<layer>/usr/bin/` with the executable bit set in git
  (`install-tree.sh` takes modes from it; `git update-index --chmod=+x`). Only an installer- or
  live-only script goes in `profiles/<layer>/airootfs/usr/local/bin/`, and it needs an entry in
  that layer's `profiledef.sh` (`file_permissions=(...)` in common, `file_permissions+=(...)` in a
  variant): mkarchiso copies the overlay with `--no-preserve=mode`.
- When an update needs an action rather than a file (enable a unit, edit a key in a file another
  package owns, fix up user state): add a migration under `system/base/usr/share/ionix/migrations/`.
- Build output (`out/`, `work/`, `localrepo/`) and generated assets are gitignored.

# installers/linux

Non-destructive, idempotent **Hanzo OS Linux overlay** lifecycle scripts for existing Linux hosts (`x86_64` and `aarch64`) and NVIDIA DGX OS.

## Scripts

- `install.sh`: installs Nix (if absent), applies the pinned `home-manager/release-25.05` profile (`hanzo-linux`, `hanzo-linux-aarch64`, `hanzo-linux-rocm`, `hanzo-linux-cuda`, `hanzo-linux-cuda-aarch64`, `hanzo-dgx`), optionally stages host KVM/FD/sysctl/OOM drop-ins (`--host-overlay`), and registers `/usr/share/wayland-sessions/hanzo-desktop.desktop` alongside GNOME.
- `apply-host-overlay.sh`: idempotently manages `90-hanzo-os-*` drop-ins (`/etc/sysctl.d`, `/etc/security/limits.d`, `/etc/systemd/system/{hanzo-vm.slice,build.slice}`, `LimitNOFILE=2097152` on `hanzod`/`hanzo`/`hanzo-vm`, `earlyoom`/`systemd-oomd` protection, NVMe udev, THP/MGLRU tmpfiles, optional `--r8127-stability` Realtek NIC stability). Never restarts live `hanzod`/VM/K3s daemons.
- `rollback.sh`: rolls back the Home Manager generation and (with `--host-overlay`) restores the pre-apply host drop-in snapshot.
- `uninstall.sh`: removes the Hanzo Wayland session, user units, and (with `--host-overlay`) all `90-hanzo-os-*` host drop-ins while leaving GNOME, host system packages, GPU drivers, and Nix intact.

## Usage

```bash
./installers/linux/install.sh --dry-run --host-overlay
./installers/linux/install.sh --host-overlay
./installers/linux/apply-host-overlay.sh --check
./installers/linux/rollback.sh --host-overlay
./installers/linux/uninstall.sh --host-overlay
```

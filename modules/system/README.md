# modules/system

Native **Hanzo OS** declarative system modules (`hanzo-os.nix`, `headless.nix`, `cluster-vm.nix`, `perf-io.nix`, `iso.nix`).

- `hanzo-os.nix`: full desktop + `hanzod` + `hanzo-appd` + `hanzo-kube` + `hanzo.os.linuxCompat` + 99 apps + `/etc/os-release` & boot branding (`Hanzo OS`, Sovereign).
- `headless.nix`: minimal headless intelligence node without display server.
- `cluster-vm.nix`: declarative cluster-node VM guest image for `hanzo-vm` (`x86_64` & `aarch64`).
- `perf-io.nix`: native SOTA block/FS I/O, ZRAM/MGLRU memory, BBR/FQ Pure-PQ mesh networking, `/etc/gitconfig`, `mold`/`lld`/`sccache` compile turbo tuning, and unified `hanzo-vfs` systemd mounting.
- `iso.nix`: bootable live and installer ISO image (`x86_64` & `aarch64`).

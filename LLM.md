# os

The desktop, headless and standalone node services use Hanzo VM on KVM.
Set `hanzo.tuning.vmRuntime.package` to a pinned package or provision
`/usr/local/bin/hanzo-vm`. Only the node service receives the KVM group from
this module. The former Windows build helper has been removed.

**Org:** hanzoai  ·  **Ecosystem:** hanzo  ·  **Canonical Factory Repo:** `https://factory.hanzo.ai/hanzoai/os` (`git@git.hanzo.zt:hanzoai/os.git`)
**Specification:** HIP-1414 (Hanzo OS — Reproducible Native and Web Runtime)

## Discovery

Edit `LLM.md` directly. `AGENTS.md`, `CLAUDE.md`, and `GEMINI.md` are relative symlinks to `LLM.md`.

## Where to look first

- `README.md` — human-facing overview, Linux overlay quick start, native Hanzo OS, and SI @ Home profiles
- `flake.nix` / `flake.lock` — pinned 25.05 + `home-manager/release-25.05` + 25.11 distroless flake
- `hosts/linux/` & `hosts/dgx/` — non-destructive Hanzo OS Linux / DGX OS Home Manager profiles (`x86_64` & `aarch64`, CUDA & AMD Strix Halo `gfx1151` ROCm)
- `installers/linux/` — idempotent Linux overlay installer (`install.sh`), host KVM/FD/sysctl/OOM drop-in manager (`apply-host-overlay.sh`), `rollback.sh`, and `uninstall.sh`
- `modules/system/` & `node/` — native Hanzo OS system modules (`hanzo-os.nix`, `headless.nix`, `iso.nix`, `mem-io-tuning.nix`, `host-hygiene.nix`, `accelerators.nix`, `native-services.nix`, `si-at-home.nix`) and Home Manager desktop module (`hanzo-desktop.nix`)
- Hanzo Factory runs `tests/verify-os.sh` on either Linux architecture for branch pushes. Pull requests and releases run the same suite from `hanzo.yml` and require Dockerfile lint with BuildKit or hadolint. Branch workers without either report the missing lint explicitly.
- `scripts/test-os-modules.sh`, `scripts/test-linux-overlay.sh`, `tests/verify-os.sh` — validation suites

## Canonical Native Stack Invariants (2026-12)

- Native stack only: `hanzo-vm` (`/dev/kvm` single-binary VMM), `hanzoai/vfs`, `hanzod` (`hanzo.service`/`hanzod.service`), `hanzo` CLI, `hanzo-engine`, `hanzo-desktop`.
- All GPU/LLM workloads MUST run under `hanzod` — never enable out-of-band LLM daemons (`ollama`, standalone `vllm`, raw `hanzo-engine serve` units outside `hanzod`).
- Production KVM/FD/OOM hardening: `LimitNOFILE=2097152`, `earlyoom`/`systemd-oomd` protecting `hanzod`/`hanzo-vm`/`sshd`/`systemd`/`gnome-shell`, `vm.max_map_count=1048576`, `fs.inotify.max_user_watches=1048576`, `fs.file-max=4194304`, TCP keepalives `60/10/6`, bounded `/dev/shm`.

---

Hanzo AI, Inc. · San Francisco, CA · https://hanzo.ai

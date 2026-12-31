# os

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
- `.hanzo/workflows/os-overlay-ci.yml` — Factory Actions CI validating Hanzo OS system modules, Linux overlay lifecycle, shellcheck, and zero-legacy invariants
- `sandbox/tools.nix` pins Go, the per-job Hanzo cache, Bun and native tsgo for both Linux architectures. Hanzo Factory and development guests import this one package set. Each job writes to its own workspace and home. The cache talks to the organization store only when IAM supplied access. `gocache prime` builds common standard packages into the immutable Nix output. Its install check rebuilds the targets using `gocache local` with an empty working cache and rejects any compile action.
- `sandbox/default.nix` & `sandbox/hanzo-runner-init.sh` — unified Native Hanzo OS Runner (`packages.<system>.runner` / `hanzo-os-runner`) sharing reproducible Nix store layers with `exec`, `dev`, `desktop`, and `admin` across CI (`hanzo-ci` over `zap+unix:///run/hanzo-broker/broker.sock`), CD/GitOps (`kubectl` + `skopeo` over Pure-PQ `https://oci.zt`), and Agentic Coding (`/v1/dev`, `/v1/agent`) on `hanzo-vm`
- `scripts/test-os-modules.sh`, `scripts/test-linux-overlay.sh`, `tests/verify-os.sh` — validation suites
- `scripts/test-sandbox-build.sh` validates build stages and sources inside native VM jobs. Buildx lint needs a reachable daemon or a named builder. Keep the host Docker socket outside the guest.

## Canonical Native Stack Invariants (2026-12)

- Native stack only: `hanzo-vm` (`/dev/kvm` single-binary VMM), `hanzoai/vfs`, `hanzod` (`hanzo.service`/`hanzod.service`), `hanzo` CLI, `hanzo-engine`, `hanzo-desktop`.
- All GPU/LLM workloads MUST run under `hanzod` — never enable out-of-band LLM daemons (`ollama`, standalone `vllm`, raw `hanzo-engine serve` units outside `hanzod`).
- Production KVM/FD/OOM hardening: `LimitNOFILE=2097152`, `earlyoom`/`systemd-oomd` protecting `hanzod`/`hanzo-vm`/`cloud-hypervisor`/`sshd`/`systemd`/`gnome-shell`, `vm.max_map_count=1048576`, `fs.inotify.max_user_watches=1048576`, `fs.file-max=4194304`, TCP keepalives `60/10/6`, bounded `/dev/shm`.

---

Hanzo AI, Inc. · San Francisco, CA · https://hanzo.ai

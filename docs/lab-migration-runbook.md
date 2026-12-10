# Sovereign AI Lab Native Hanzo OS Migration Runbook

Hardware inventory and non-destructive cutover plan for the 3-node Hanzo lab (`evo`, `van`, `dgx`).

## Node Inventory & Cutover Order

| Order | Host | IP / Direct Link | Hardware | Flake Target | Foundation Policy |
|---|---|---|---|---|---|
| 1 | `evo` | `10.0.0.57` / `192.168.77.1` | AMD Ryzen AI MAX+ 395 (Strix Halo `gfx1151`, 32T, 128 GiB), Lexar NQ790 2TB NVMe, MT7925 Wi-Fi 7 | `nixosConfigurations.hanzo-os-evo` | **First physical native Hanzo OS cutover** (explicit operator approval required before disk partition/write) |
| 2 | `van` | `10.0.0.235` | Dual Intel Xeon E5-2680 v4 (56T, 64 GiB ECC), Matrox G200eR2, Crucial MX500 1TB SATA | `nixosConfigurations.hanzo-os-van` | Second native cutover (headless Quasar witness + k3s server) after `evo` soaks 72h |
| 3 | `dgx` | `10.0.0.19` / `192.168.77.2` | NVIDIA GB10 Grace Blackwell (20 ARM64 cores, 128 GiB), Samsung 3.7TB NVMe | `homeConfigurations.hanzo-dgx` | **Preserve NVIDIA DGX OS foundation** via Home Manager until native CUDA/GB10 benchmark parity is verified |

## Pre-Cutover Off-Machine Backup & Data Preservation (Mandatory)

Before any physical disk modification on `evo` (or `van`):

1. **Quasar/Kine quorum check**: Confirm `dgx` + `van` hold 2/3 Quasar quorum and PG18 primary/standby replication is zero-lag (`pg_stat_subscription`).
2. **Off-machine backup to `dgx` (`/data/backups/evo-pre-hanzo-os/`)**:
   - PostgreSQL 18 logical dump (`pg_dumpall`) + `local-prod/cloud-data` + `local-testnet/cloud-data` + `/etc/{cloud,iam-signing-keys,o11y,zen}`
   - Local models under `/data/models` (or preserve dedicated `/data` partition untouched)
   - `/etc/rancher/k3s` node token & TLS state, `~/.config/systemd/user/`, `~/.ssh/`
   - Verify backup checksums (`sha256sum -c`) and restore-test `pg_dumpall` on `dgx` before touching `evo` disks.
3. **Dual-boot / Rollback Path**:
   - Keep existing Ubuntu root partition intact (shrink or install Hanzo OS onto a separate partition/drive, e.g., dedicated NVMe partition `hanzo-evo-root`) so UEFI `systemd-boot` can boot back into Ubuntu in <60s with zero data loss.

## Declarative Control-Plane Resource Guardrails

Every Hanzo OS profile (`hanzo-os`, `headless`, `hanzo-desktop`, `evo`, `van`) ships with the verified systemd resource guardrails:

- `hanzod.service`: `Nice=0`, `CPUQuota=200%`, `MemoryMax=2G`, `TimeoutStopSec=5`, `KillMode=mixed`
- `k3s.service`: `CPUQuota=400%`, `TimeoutStopSec=15`

These prevent consensus leader transitions or client retry storms from saturating host CPU or hanging `stop-sigterm` for 90s.

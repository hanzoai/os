# runtime/systemd

Reference systemd units for the Hanzo OS local intelligence runtime (`hanzod.service`) and Wayland desktop session (`hanzo-desktop.target`).

- `hanzod.service`: local-first (`After=network.target`), `LimitNOFILE=2097152`, `ManagedOOMPreference=avoid`, `CPUQuota=200%`, `MemoryMax=2G`, `TimeoutStopSec=5`, `KillMode=mixed`.
- System-level Ubuntu overlay drop-ins (`OOMScoreAdjust=-500`, `MemoryLow=1G`, `hanzo-vm.slice`, `build.slice`) are managed by `installers/ubuntu/apply-host-overlay.sh`.

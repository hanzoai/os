# os

The native Linux VM profile uses `hanzo-vm` on KVM. Supply the pinned package
through `hanzo.tuning.vmRuntime.package` or provision the binary beside
`hanzod` in the host bin directory. Only the node service receives the KVM
group through this module. EVO leaves the separate Windows helper disabled.

**Org:** hanzoai  ·  **Ecosystem:** hanzo  ·  **Path:** `/Users/a/work/hanzo/hanzoai/os`
**Origin:** https://github.com/hanzoai/os.git

## Discovery

This file (`CLAUDE.md`) is the canonical agent-facing readme; `LLM.md` is a symlink to it. Update either name and both stay in sync.

## Where to look first

- `README.md` — human-facing overview (if present)
- `package.json` / `Cargo.toml` / `pyproject.toml` / `go.mod` — language & deps
- `.github/workflows/` — CI surface
- `docs/` — extended docs (if present)

## Sibling repos

See the org-level `LLM.md` at `/Users/a/work/hanzo/hanzoai/LLM.md` for the full inventory of sibling repos and inter-repo dependencies.

# os

The desktop, headless and standalone node services use Hanzo VM on KVM.
Set `hanzo.tuning.vmRuntime.package` to a pinned package or provision
`/usr/local/bin/hanzo-vm`. Only the node service receives the KVM group from
this module. The former Windows build helper has been removed.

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

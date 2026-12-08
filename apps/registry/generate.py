#!/usr/bin/env python3
"""Generate Hanzo OS desktop launchers and Quickshell app registry from app-catalog.json.

IAM + Entitlement service + hanzod + Cloud ingress strictly enforce paid access.
This generator only emits open-source launcher metadata invoking `hanzo-desktop-open <id>`.
License: MIT OR Apache-2.0
"""
import argparse
import json
import pathlib
import sys


def desktop_entry(app: dict) -> str:
    app_id = app["id"]
    name = app["name"]
    suite = app.get("suite", "Hanzo")
    tier = app.get("tier", "free")
    hip = app.get("hip", "")
    comment = f"{name} ({suite}, {tier})" + (f" [{hip}]" if hip else "")
    return "\n".join([
        "[Desktop Entry]",
        "Type=Application",
        "Version=1.5",
        f"Name={name}",
        f"GenericName=Hanzo {suite}",
        f"Comment={comment}",
        f"Exec=hanzo-desktop-open {app_id}",
        "Terminal=false",
        "Icon=applications-internet",
        "Categories=Network;Hanzo;",
        f"Keywords=hanzo;{app_id};{suite.lower().replace(' ', ';')};{tier};",
        f"X-Hanzo-App-Id={app_id}",
        f"X-Hanzo-Suite={suite}",
        f"X-Hanzo-Tier={tier}",
        f"X-Hanzo-Status={app.get('status', 'beta')}",
        "",
    ])


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate Hanzo 99-app launchers & registry")
    parser.add_argument(
        "--catalog",
        type=pathlib.Path,
        default=pathlib.Path(__file__).resolve().parent / "app-catalog.json",
    )
    parser.add_argument("--desktop-dir", type=pathlib.Path, required=True)
    parser.add_argument("--registry-out", type=pathlib.Path, required=True)
    args = parser.parse_args()

    data = json.loads(args.catalog.read_text(encoding="utf-8"))
    apps = data.get("apps", [])
    if not apps:
        print("generate.py: catalog contains zero apps", file=sys.stderr)
        return 1

    args.desktop_dir.mkdir(parents=True, exist_ok=True)
    args.registry_out.parent.mkdir(parents=True, exist_ok=True)

    normalized = []
    for app in apps:
        app_id = app["id"]
        entry_path = args.desktop_dir / f"hanzo-app-{app_id}.desktop"
        entry_path.write_text(desktop_entry(app), encoding="utf-8")
        normalized.append({
            "id": app_id,
            "name": app["name"],
            "suite": app.get("suite", "Hanzo"),
            "tier": app.get("tier", "free"),
            "status": app.get("status", "beta"),
            "hip": app.get("hip", ""),
            "number": app.get("number"),
            "workspaceRoute": app.get("workspaceRoute", f"/{app_id}"),
            "embedMode": app.get("embedMode", "redirect"),
            "url": app["url"],
            "desktopFile": f"hanzo-app-{app_id}.desktop",
        })

    registry_payload = {
        "version": data.get("version", "1.0.0"),
        "source": data.get("source", "https://hanzo.app/.well-known/app-catalog.json"),
        "entitlementOwner": "iam+entitlement-service+hanzod+cloud-ingress",
        "count": len(normalized),
        "apps": normalized,
    }
    args.registry_out.write_text(json.dumps(registry_payload, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {len(normalized)} desktop entries in {args.desktop_dir} and {args.registry_out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

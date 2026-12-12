# apps/bundles — Verified local application bundles (.zip + manifest.json + sha256)
# License: MIT OR Apache-2.0
{ pkgs }:

let
  hanzoAppBundles = pkgs.runCommand "hanzo-app-bundles" {
    nativeBuildInputs = [ pkgs.zip pkgs.jq pkgs.coreutils ];
  } ''
    mkdir -p "$out/chat"
    cp ${./chat/index.html} "$out/chat/index.html"
    SHA="$(sha256sum "$out/chat/index.html" | awk '{print $1}')"
    jq -n --arg sha "$SHA" '{
      id: "chat",
      name: "Hanzo Chat",
      version: "1.0.0",
      entry: "index.html",
      entry_sha256: $sha,
      offline_capable: true,
      permissions: ["local-ai"]
    }' > "$out/chat/manifest.json"
    (cd "$out/chat" && zip -q -r "$out/chat.zip" index.html manifest.json)
  '';
in
{
  inherit hanzoAppBundles;
}

# Unified Native Hanzo OS Execution Base — Sandboxes & CI/CD/GitOps/Agentic Runner.
#
# One reproducible Nix expression sharing identical store layers across all
# execution classes (`exec`, `dev`, `desktop`, `admin`, and unified `runner` /
# `hanzo-os-runner`). Every workload runs natively inside `hanzo-vm` (`/dev/kvm`)
# with zero Docker daemon, zero plain HTTP, and zero `.svc` DNS:
#   - CI (`hanzo-ci`): `/bin/hanzo-runner-init` under `tini`, Pure-PQ ZAP broker
#     (`zap+unix:///run/hanzo-broker/broker.sock`), `/etc/hanzo/pq-zap-tls/ca.crt`
#     trust, and `:host` native VM execution via `runner` (`hanzo-runner`).
#   - CD & GitOps (`hanzo-cd` / `hanzo-build`): `kubectl`, `skopeo` preconfigured
#     against Pure-PQ `https://oci.zt` (`/etc/hanzo/registries.yaml`), `git`,
#     `openssh`, `jq`, `zstd`, and native `runner oci-push`.
#   - Agentic Coding (`/v1/dev`, `/v1/agent`, `hanzo dev`): `go`, `rustc`,
#     `cargo`, `bun`, `tsgo`, `python3`, `uv`, `gcc`, `gnumake`, `pkg-config`,
#     `ripgrep`, `fd`, defaulting to idle `sleep infinity` when no CI env is set.
{ pkgs, runnerPkg ? null, hanzoCliPkg ? null }:

let
  inherit (pkgs) lib dockerTools buildEnv runCommand writeTextDir;

  created = "1970-01-01T00:00:01Z";

  user = "sandbox";
  uid = "1000";
  gid = "1000";
  runnerCompatUid = "1001";
  home = "/home/${user}";
  work = "/work";
  dataDir = "/data";

  inherit (import ./tools.nix { inherit pkgs; }) runnerBun tsgo compiler cache;

  # Shared across every class so `exec`, `dev`, `admin`, and `runner` share the
  # exact same base Nix store layers on disk and in the OCI registry.
  base = with pkgs; [
    bashInteractive
    coreutils
    findutils
    gnugrep
    gnused
    gawk
    diffutils
    patch
    gnutar
    gzip
    xz
    zstd
    curl
    wget
    cacert
    git
    openssh
    jq
    ripgrep
    fd
    tree
    less
    procps
    tini
    runnerBun
    tsgo
  ];

  uvPackages = lib.optional (pkgs ? uv) pkgs.uv;

  devToolchain = (with pkgs; [
    python3
    compiler
    cache
    gcc
    gnumake
    bison
    flex
    zlib
    zlib.dev
    perl
    pkg-config
    rustc
    cargo
  ]) ++ uvPackages;

  cdGitOpsToolchain = with pkgs; [
    kubectl
    skopeo
  ];

  hanzoRunnerInit = runCommand "hanzo-runner-init" { } ''
    mkdir -p "$out/bin" "$out/usr/local/bin"
    install -m 0755 ${./hanzo-runner-init.sh} "$out/bin/hanzo-runner-init"
    ln -s /bin/hanzo-runner-init "$out/usr/local/bin/hanzo-runner-init"
  '';

  # When a compiled first-party `runner` package is supplied, expose both
  # `runner` and `hanzo-runner` in `/bin` and `/usr/local/bin` (matching
  # apps/platform/broker.go). Otherwise install a fail-closed delegation stub
  # that resolves `/run/hanzo-bin/runner` when bind-mounted by hanzo-vm.
  runnerBinLinks =
    if runnerPkg != null then
      runCommand "hanzo-runner-bins" { } ''
        mkdir -p "$out/bin" "$out/usr/local/bin"
        ln -s "${runnerPkg}/bin/runner" "$out/bin/runner"
        ln -s "${runnerPkg}/bin/runner" "$out/bin/hanzo-runner"
        ln -s /bin/runner "$out/usr/local/bin/runner"
        ln -s /bin/hanzo-runner "$out/usr/local/bin/hanzo-runner"
      ''
    else
      runCommand "hanzo-runner-host-shim" { } ''
        mkdir -p "$out/bin" "$out/usr/local/bin"
        cat > "$out/bin/runner" <<'EOF'
#!/bin/sh
set -eu
for candidate in "''${HANZO_RUNNER_BIN:-}" /run/hanzo-bin/runner "''${HOME:-/home/sandbox}/.local/bin/runner"; do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    exec "$candidate" "$@"
  fi
done
echo "runner: no baked or host-mounted (/run/hanzo-bin/runner) binary present" >&2
exit 127
EOF
        chmod 0755 "$out/bin/runner"
        ln -s /bin/runner "$out/bin/hanzo-runner"
        ln -s /bin/runner "$out/usr/local/bin/runner"
        ln -s /bin/hanzo-runner "$out/usr/local/bin/hanzo-runner"
      '';

  hanzoCliLinks = lib.optional (hanzoCliPkg != null) (
    runCommand "hanzo-cli-links" { } ''
      mkdir -p "$out/bin" "$out/usr/local/bin"
      ln -s "${hanzoCliPkg}/bin/hanzo" "$out/bin/hanzo"
      ln -s /bin/hanzo "$out/usr/local/bin/hanzo"
    ''
  );

  passwd = writeTextDir "etc/passwd" ''
    root:x:0:0:root:/root:/bin/sh
    ${user}:x:${uid}:${gid}:sandbox:${home}:${pkgs.bashInteractive}/bin/bash
    runner:x:${runnerCompatUid}:${runnerCompatUid}:runner:${home}:${pkgs.bashInteractive}/bin/bash
    nobody:x:65534:65534:nobody:/:/bin/false
  '';

  group = writeTextDir "etc/group" ''
    root:x:0:
    ${user}:x:${gid}:
    runner:x:${runnerCompatUid}:
    nobody:x:65534:
  '';

  nsswitch = writeTextDir "etc/nsswitch.conf" ''
    passwd: files
    group: files
    shadow: files
    hosts: files dns
    networks: files
    protocols: files
    services: files
  '';

  hostsFile = writeTextDir "etc/hosts" ''
    127.0.0.1 localhost
    ::1 localhost
  '';

  osRelease = class: writeTextDir "etc/os-release" ''
    PRETTY_NAME="Hanzo OS (${class})"
    NAME="Hanzo OS"
    ID=hanzo
    VARIANT_ID=${class}
    HOME_URL="https://hanzo.ai"
  '';

  caCertificates = runCommand "hanzo-sandbox-cacert" { } ''
    mkdir -p "$out/etc/ssl/certs" "$out/etc/hanzo/pq-zap-tls"
    ln -s "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" "$out/etc/ssl/certs/ca-bundle.crt"
    ln -s "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" "$out/etc/ssl/certs/ca-certificates.crt"
  '';

  # Pure-PQ TLS 1.3 native Hanzo ZT OCI registry configuration for both
  # hanzo-vm / k3s (/etc/hanzo/registries.yaml) and skopeo (/etc/containers/*).
  ociRegistriesConfig = runCommand "hanzo-oci-zt-config" { } ''
    mkdir -p "$out/etc/hanzo" "$out/etc/containers"
    cat > "$out/etc/hanzo/registries.yaml" <<'EOF'
# Managed declaratively by Hanzo OS Unified Runner.
# Mirrors oci.hanzo.ai directly over native Hanzo ZT Pure-PQ TLS 1.3 (https://oci.zt).
mirrors:
  "oci.hanzo.ai":
    endpoint:
      - "https://oci.zt"
EOF
    cat > "$out/etc/containers/registries.conf" <<'EOF'
unqualified-search-registries = ["oci.zt", "oci.hanzo.ai"]

[[registry]]
prefix = "oci.hanzo.ai"
location = "oci.hanzo.ai"
insecure = false

[[registry.mirror]]
location = "oci.zt"
insecure = false

[[registry]]
prefix = "oci.zt"
location = "oci.zt"
insecure = false
EOF
    cat > "$out/etc/containers/policy.json" <<'EOF'
{
  "default": [{ "type": "insecureAcceptAnything" }],
  "transports": {
    "docker-daemon": { "": [{ "type": "reject" }] }
  }
}
EOF
  '';

  toolchains = {
    exec = (with pkgs; [ python3 ]) ++ uvPackages;
    dev = devToolchain;
    desktop = with pkgs; [
      python3
      compiler
      cache
      gcc
      gnumake
      (if xorg ? xvfb then xorg.xvfb else xorg.xorgserver)
    ];
    admin = devToolchain ++ cdGitOpsToolchain;
    runner = devToolchain ++ cdGitOpsToolchain ++ [ runnerBinLinks ] ++ hanzoCliLinks;
  };

  mkImage = class: packages:
    let
      isRunner = class == "runner";
    in
    dockerTools.buildLayeredImage {
      name = if isRunner then "oci.hanzo.ai/hanzoai/runner" else "sandbox";
      tag = if isRunner then "1.0.0" else class;
      inherit created;
      maxLayers = 64;

      contents = buildEnv {
        name = "hanzo-os-${class}";
        paths = base ++ packages ++ [
          hanzoRunnerInit
          passwd
          group
          nsswitch
          hostsFile
          (osRelease class)
          caCertificates
          ociRegistriesConfig
        ];
        pathsToLink = [ "/bin" "/usr" "/lib" "/share" "/etc" "/include" ];
      };

      extraCommands = ''
        mkdir -p work data tmp var/tmp run/hanzo-broker etc/hanzo/pq-zap-tls \
          ${lib.removePrefix "/" home}/.local/bin \
          ${lib.removePrefix "/" home}/.cache \
          ${lib.removePrefix "/" home}/.config
        chmod 1777 tmp var/tmp work data run/hanzo-broker
        chmod 0777 ${lib.removePrefix "/" home} \
          ${lib.removePrefix "/" home}/.local \
          ${lib.removePrefix "/" home}/.local/bin \
          ${lib.removePrefix "/" home}/.cache \
          ${lib.removePrefix "/" home}/.config
      '';

      config = {
        Entrypoint = [ "${pkgs.tini}/bin/tini" "--" "/bin/hanzo-runner-init" ];
        Cmd = [ "sleep" "infinity" ];
        WorkingDir = work;
        User = "${uid}:${gid}";
        Env = [
          "PATH=${home}/.local/bin:/usr/local/bin:/bin"
          "HOME=${home}"
          "USER=${user}"
          "GOTOOLCHAIN=local"
          "GOCACHEPROG=/bin/gocache local"
          "GOFLAGS=-p=2"
          "CARGO_BUILD_JOBS=2"
          "HANZO_WORK_DIR=${work}"
          "HANZO_DATA_DIR=${dataDir}"
          "HANZO_VM_RUNTIME=hanzo-vm"
          "HANZO_OCI_REGISTRY=https://oci.zt"
          "HANZO_PQ_CA_CERT=/etc/hanzo/pq-zap-tls/ca.crt"
          "LANG=C.UTF-8"
          "LC_ALL=C.UTF-8"
          "TZ=UTC"
          "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
          "SSL_CERT_DIR=/etc/ssl/certs:/etc/hanzo/pq-zap-tls"
          "GIT_SSL_CAINFO=/etc/ssl/certs/ca-bundle.crt"
          "PIP_DISABLE_PIP_VERSION_CHECK=1"
          "BUN_INSTALL_CACHE_DIR=${home}/.bun/install/cache"
        ];
        Labels = {
          "org.opencontainers.image.title" = "Hanzo OS (${class})";
          "org.opencontainers.image.vendor" = "Hanzo AI";
          "org.opencontainers.image.source" = "https://factory.hanzo.ai/hanzoai/os";
          "org.opencontainers.image.licenses" = "MIT OR Apache-2.0";
          "ai.hanzo.os.class" = class;
          "ai.hanzo.vm.runtime" = "hanzo-vm";
        };
      };
    };

  images = lib.mapAttrs mkImage toolchains;
in
images // {
  hanzo-os-runner = images.runner;
}

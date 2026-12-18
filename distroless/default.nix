# Hanzo OS Distroless — sovereign, reproducible, multi-arch OCI base images.
#
# Three minimal tiers built directly from pinned Nix inputs (zero legacy base
# distros, zero floating tags, 100% sovereign Hanzo OS closure):
#
#   oci.hanzo.ai/hanzoai/os:static  Zero shell, zero libc — static Go/Rust services
#   oci.hanzo.ai/hanzoai/os:cc      + glibc, libgcc_s, libstdc++, zlib, OpenSSL 3.5+ PQ
#   oci.hanzo.ai/hanzoai/os:base    + tini, busybox, curl & openssl CLI (OpenSSL 3.5+ PQ)
#
# Every tier pins `created` to the Unix epoch so identical inputs produce
# byte-identical OCI layers and digests on both x86_64-linux and aarch64-linux.
{ pkgs }:

let
  inherit (pkgs) lib dockerTools runCommand writeTextDir;

  # Hard guard: OpenSSL >= 3.5.0 is required for native NIST PQC support
  # (X25519MLKEM768, ML-KEM-512/768/1024, ML-DSA-44/65/87, SLH-DSA).
  _assertOpenSSL =
    assert lib.assertMsg
      (lib.versionAtLeast pkgs.openssl.version "3.5.0")
      "hanzoai/os distroless requires OpenSSL >= 3.5.0 for NIST PQC (got ${pkgs.openssl.version})";
    true;

  created = "1970-01-01T00:00:01Z";
  nonrootUid = "65532";
  nonrootGid = "65532";

  commonLabels = variant: description: {
    "org.opencontainers.image.title" = "Hanzo OS Distroless (${variant})";
    "org.opencontainers.image.description" = description;
    "org.opencontainers.image.vendor" = "Hanzo AI";
    "org.opencontainers.image.source" = "https://github.com/hanzoai/os";
    "org.opencontainers.image.licenses" = "MIT OR Apache-2.0";
    "ai.hanzo.os.variant" = variant;
  };

  # CA bundle exposed at both /etc/ssl/certs/ca-bundle.crt and
  # /etc/ssl/certs/ca-certificates.crt (Go, Rust, OpenSSL, curl conventions).
  caCertificates = runCommand "hanzo-distroless-cacert" { } ''
    mkdir -p "$out/etc/ssl/certs"
    ln -s "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" "$out/etc/ssl/certs/ca-bundle.crt"
    ln -s "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" "$out/etc/ssl/certs/ca-certificates.crt"
  '';

  # IANA tzdata exposed at /usr/share/zoneinfo.
  zoneinfo = runCommand "hanzo-distroless-zoneinfo" { } ''
    mkdir -p "$out/usr/share"
    ln -s "${pkgs.tzdata.out}/share/zoneinfo" "$out/usr/share/zoneinfo"
  '';

  mkPasswd = shell: writeTextDir "etc/passwd" ''
    root:x:0:0:root:/root:${shell}
    nonroot:x:${nonrootUid}:${nonrootGid}:nonroot:/home/nonroot:${shell}
    nobody:x:65534:65534:nobody:/nonexistent:/sbin/nologin
  '';

  groupFile = writeTextDir "etc/group" ''
    root:x:0:
    nonroot:x:${nonrootGid}:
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
    ethers: files
    rpc: files
  '';

  hostsFile = writeTextDir "etc/hosts" ''
    127.0.0.1 localhost
    ::1 localhost
  '';

  osRelease = variant: writeTextDir "etc/os-release" ''
    PRETTY_NAME="Hanzo OS Distroless (${variant})"
    NAME="Hanzo OS"
    ID=hanzo
    VARIANT_ID=${variant}
    HOME_URL="https://hanzo.ai"
  '';

  # Empty world-writable /tmp (1777) and /home/nonroot owned by 65532:65532.
  baseDirsFakeRoot = ''
    mkdir -p tmp var/tmp home/nonroot
    chmod 1777 tmp var/tmp
    chown ${nonrootUid}:${nonrootGid} home/nonroot
    chmod 0755 home/nonroot
  '';

  staticEnv = [
    "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt"
    "SSL_CERT_DIR=/etc/ssl/certs"
    "TZ=UTC"
    "TZDIR=/usr/share/zoneinfo"
    "HOME=/home/nonroot"
    "LANG=C.UTF-8"
    "LC_ALL=C.UTF-8"
  ];

  # Standard FHS PT_INTERP dynamic loader path per architecture.
  dynamicLoader =
    if pkgs.stdenv.hostPlatform.isAarch64 then
      { dir = "lib"; name = "ld-linux-aarch64.so.1"; }
    else
      { dir = "lib64"; name = "ld-linux-x86-64.so.2"; };

  # Runtime shared libraries and FHS dynamic linker for CGO / C++ / Rust
  # dynamic binaries, including OpenSSL 3.5+ with native NIST PQC.
  ccRuntime = runCommand "hanzo-distroless-cc-runtime" { } ''
    mkdir -p "$out/lib" "$out/usr/lib" "$out/${dynamicLoader.dir}" "$out/etc/ssl"

    for dir in \
      "${pkgs.glibc.out}/lib" \
      "${pkgs.gcc-unwrapped.lib}/lib" \
      "${pkgs.zlib.out}/lib" \
      "${pkgs.openssl.out}/lib"; do
      for f in "$dir"/*.so*; do
        [ -e "$f" ] || continue
        base=$(basename "$f")
        if [ ! -e "$out/lib/$base" ]; then
          ln -s "$f" "$out/lib/$base"
        fi
      done
    done

    ln -s "${pkgs.openssl.out}/lib/engines-3" "$out/lib/engines-3"
    ln -s "${pkgs.openssl.out}/lib/ossl-modules" "$out/lib/ossl-modules"
    ln -s "${pkgs.openssl.out}/etc/ssl/openssl.cnf" "$out/etc/ssl/openssl.cnf"

    for f in "$out/lib"/*; do
      base=$(basename "$f")
      ln -s "/lib/$base" "$out/usr/lib/$base"
    done

    if [ ! -e "$out/${dynamicLoader.dir}/${dynamicLoader.name}" ]; then
      ln -s "${pkgs.glibc.out}/lib/${dynamicLoader.name}" "$out/${dynamicLoader.dir}/${dynamicLoader.name}"
    fi
  '';

  ccEnv = staticEnv ++ [
    "LD_LIBRARY_PATH=/lib:/usr/lib"
    "OPENSSL_CONF=/etc/ssl/openssl.cnf"
  ];

  # Copy only the curl ELF binary (excluding the wcurl bash script) so `base`
  # stays lean and free of a separate bash closure while keeping full OpenSSL
  # 3.5+ PQ TLS support.
  curlBinOnly = runCommand "hanzo-distroless-curl" { } ''
    mkdir -p "$out/bin"
    cp "${pkgs.curlMinimal.bin}/bin/curl" "$out/bin/curl"
    chmod 0555 "$out/bin/curl"
  '';

  # Copy only the openssl ELF binary (excluding c_rehash) for TLS/PQ diagnostics
  # in init, backup, and sidecar containers.
  opensslBinOnly = runCommand "hanzo-distroless-openssl" { } ''
    mkdir -p "$out/bin"
    cp "${pkgs.openssl.bin}/bin/openssl" "$out/bin/openssl"
    chmod 0555 "$out/bin/openssl"
  '';

  # Standard /usr/bin convenience symlinks expected by CronJob/sidecar scripts.
  baseUsrBin = runCommand "hanzo-distroless-base-usr-bin" { } ''
    mkdir -p "$out/usr/bin"
    ln -s /bin/env "$out/usr/bin/env"
    ln -s /bin/sh "$out/usr/bin/sh"
    ln -s /bin/curl "$out/usr/bin/curl"
    ln -s /bin/openssl "$out/usr/bin/openssl"
    ln -s /bin/tini "$out/usr/bin/tini"
  '';

  distroless-static = dockerTools.buildLayeredImage {
    name = "oci.hanzo.ai/hanzoai/os";
    tag = "static";
    inherit created;
    maxLayers = 64;

    contents = [
      caCertificates
      zoneinfo
      (mkPasswd "/sbin/nologin")
      groupFile
      nsswitch
      hostsFile
      (osRelease "static")
    ];

    fakeRootCommands = baseDirsFakeRoot;

    config = {
      User = "${nonrootUid}:${nonrootGid}";
      Env = staticEnv;
      Labels = commonLabels "static"
        "Sovereign zero-shell, zero-libc distroless base image for static Go and Rust services";
    };
  };

  distroless-cc = assert _assertOpenSSL; dockerTools.buildLayeredImage {
    name = "oci.hanzo.ai/hanzoai/os";
    tag = "cc";
    inherit created;
    maxLayers = 64;

    contents = [
      caCertificates
      zoneinfo
      (mkPasswd "/sbin/nologin")
      groupFile
      nsswitch
      hostsFile
      (osRelease "cc")
      ccRuntime
    ];

    fakeRootCommands = baseDirsFakeRoot;

    config = {
      User = "${nonrootUid}:${nonrootGid}";
      Env = ccEnv;
      Labels = (commonLabels "cc"
        "Sovereign zero-shell distroless C/C++/CGO/Rust runtime image with OpenSSL ${pkgs.openssl.version} PQ")
        // {
          "ai.hanzo.os.openssl.version" = pkgs.openssl.version;
        };
    };
  };

  distroless-base = assert _assertOpenSSL; dockerTools.buildLayeredImage {
    name = "oci.hanzo.ai/hanzoai/os";
    tag = "base";
    inherit created;
    maxLayers = 64;

    contents = [
      caCertificates
      zoneinfo
      (mkPasswd "/bin/sh")
      groupFile
      nsswitch
      hostsFile
      (osRelease "base")
      ccRuntime
      pkgs.tini
      pkgs.busybox
      curlBinOnly
      opensslBinOnly
      baseUsrBin
    ];

    fakeRootCommands = baseDirsFakeRoot;

    config = {
      Entrypoint = [ "/bin/tini" "--" ];
      Cmd = [ "/bin/sh" ];
      User = "${nonrootUid}:${nonrootGid}";
      Env = ccEnv ++ [
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
      ];
      Labels = (commonLabels "base"
        "Sovereign minimal base image with tini, busybox, curl, and OpenSSL ${pkgs.openssl.version} PQ for init/CronJobs/sidecars")
        // {
          "ai.hanzo.os.openssl.version" = pkgs.openssl.version;
        };
    };
  };
in
{
  inherit distroless-static distroless-cc distroless-base;
}

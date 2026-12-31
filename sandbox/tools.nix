# Both architectures use the same compiler releases and immutable input hashes.
{ pkgs }:
let
  system = pkgs.stdenv.hostPlatform.system;
  # Release SHASUMS256.txt. The baseline x64 binary supports guests without AVX2.
  bunVersion = "1.3.9";
  bunArchive = arch: sha256: pkgs.fetchurl {
    url = "https://github.com/oven-sh/bun/releases/download/bun-v${bunVersion}/bun-linux-${arch}.zip";
    inherit sha256;
  };
  bunSources = {
    x86_64-linux = bunArchive "x64-baseline" "104d4d037f4b35e10215c0507e1779691f39c57bd91ddeefe11cad781e3fc4b9";
    aarch64-linux = bunArchive "aarch64" "a2c2862bcc1fd1c0b3a8dcdc8c7efb5e2acd871eb20ed2f17617884ede81c844";
  };
  runnerBun = pkgs.bun.overrideAttrs (_: {
    version = bunVersion;
    src = bunSources.${system};
    passthru.sources = bunSources;
  });

  tsArch = if system == "aarch64-linux" then "arm64" else "x64";
  tsgo = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "tsgo";
    version = "7.0.0-dev.20260707.2";
    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/@typescript/native-preview-linux-${tsArch}/-/native-preview-linux-${tsArch}-${version}.tgz";
      hash = {
        aarch64-linux = "sha512-iITBa2WjjTI5N9t5l7Z4KoOSI+2zBlhbvFzsD/f8qX8QoKjz/Y4DPyBDgezYi8nkqjjksbgSOJ3/ykzhwrB9cg==";
        x86_64-linux = "sha512-du0dzi6y97Po5vDNdPJTyyijHCpaS22JLRnKZEJXBDaO9gCIymOv/5QQokFRuOlQm0bWl3i9PF4OVdGP6uAOQA==";
      }.${system};
    };
    dontBuild = true;
    dontStrip = true;
    installPhase = ''
      install -Dm755 lib/tsgo "$out/lib/tsgo/tsgo"
      install -m644 lib/*.d.ts "$out/lib/tsgo/"
      mkdir -p "$out/bin"
      ln -s "$out/lib/tsgo/tsgo" "$out/bin/tsgo"
    '';
  };

  # Nix stores the compiler once, independently of the runner revision.
  goArch = { aarch64-linux = "arm64"; x86_64-linux = "amd64"; }.${system};
  compiler = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "hanzo-go";
    version = "1.27.5";
    src = pkgs.fetchurl {
      url = "https://go.dev/dl/go${version}.linux-${goArch}.tar.gz";
      sha256 = {
        x86_64-linux = "174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91";
        aarch64-linux = "6646f0fca41f88090aef3ebbfc2b93a80b33c329f16f8a140302809eea0ebbdb";
      }.${system};
    };
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      mkdir -p "$out/bin" "$out/usr/local/go"
      cp -a . "$out/usr/local/go/"
      ln -s "$out/usr/local/go/bin/go" "$out/bin/go"
      ln -s "$out/usr/local/go/bin/gofmt" "$out/bin/gofmt"
      test "$("$out/bin/go" env GOVERSION)" = go${version}
    '';
  };

  # The cache speaks the native Go protocol and has no module dependencies.
  # Fetch the fixed source at image build time, never in a job.
  cache = pkgs.stdenvNoCC.mkDerivation {
    pname = "hanzo-gocache";
    version = "c74b0490c88e";
    src = pkgs.fetchurl {
      url = "https://factory.hanzo.ai/v1/repos/hanzoai/ci/archive/c74b0490c88e2cf74d7f62e7b7c5c83de8258c1c.tar.gz";
      sha256 = "8055625ac8fbef07c2138ae07b480329e184ad7b535de49882211dee3afdd672";
    };
    nativeBuildInputs = [ compiler ];
    env = {
      CGO_ENABLED = "0";
      GOTOOLCHAIN = "local";
      GOPROXY = "off";
      GOWORK = "off";
    };
    buildPhase = ''
      GOCACHE="$TMPDIR/cache" go -C gocache build -p 2 -mod=readonly -trimpath -ldflags="-s -w -X main.imageDir=$out/share/hanzo/go" -o "$TMPDIR/gocache" .
    '';
    installPhase = ''
      install -Dm755 "$TMPDIR/gocache" "$out/bin/gocache"
      # Seed only common standard packages, offline. Never capture a checkout.
      GOCACHE="$TMPDIR/prime" GOCACHEPROG="$out/bin/gocache prime" \
        go build -p 2 net/http/httptest testing archive/tar archive/zip
      test -s "$out/share/hanzo/go/index"
    '';
    doInstallCheck = true;
    installCheckPhase = ''
      # An empty, distinct guest must read packages in place without compiling.
      GOCACHE="$TMPDIR/empty" GOCACHEPROG="$out/bin/gocache local" \
        go build -p 2 -x net/http/httptest testing archive/tar archive/zip 2>"$TMPDIR/trace"
      if grep -F '/compile ' "$TMPDIR/trace"; then exit 1; fi
      du -sh "$out/share/hanzo/go"
    '';
  };
in
{ inherit runnerBun tsgo compiler cache; }

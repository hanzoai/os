{
  description = "Hanzo OS — One Hanzo OS, Multiple Foundations (NixOS, Ubuntu/DGX, macOS, Headless, ISO, Sandboxes)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05";
    # NixOS 25.11 carries OpenSSL 3.6.x (native NIST PQC: X25519MLKEM768,
    # ML-KEM, ML-DSA, SLH-DSA) for the sovereign distroless container base
    # image family without perturbing the 25.05 NixOS/Home Manager/sandbox pins.
    nixpkgs-distroless.url = "github:NixOS/nixpkgs/nixos-25.11";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quickshell = {
      url = "github:quickshell-mirror/quickshell";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-distroless, home-manager, quickshell, ... }:
    let
      lib = nixpkgs.lib;
      linuxSystems = [ "x86_64-linux" "aarch64-linux" ];
      darwinSystems = [ "aarch64-darwin" "x86_64-darwin" ];
      allSystems = linuxSystems ++ darwinSystems;

      quickshellOverlay = final: prev:
        lib.optionalAttrs (quickshell.packages ? ${prev.stdenv.hostPlatform.system}) {
          quickshell = quickshell.packages.${prev.stdenv.hostPlatform.system}.default;
        };

      pkgsFor = system: import nixpkgs {
        inherit system;
        overlays = [ quickshellOverlay ];
      };

      forLinux = f: lib.genAttrs linuxSystems (system: f system (pkgsFor system));
      forAll = f: lib.genAttrs allSystems (system: f system (pkgsFor system));

      mkNixos = { system, extraModules ? [ ] }:
        lib.nixosSystem {
          inherit system;
          specialArgs = { inherit self home-manager; };
          modules = [
            { nixpkgs.overlays = [ quickshellOverlay ]; }
          ] ++ extraModules;
        };

      mkHome = { system, extraModules ? [ ] }:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          extraSpecialArgs = { inherit self; };
          modules = extraModules;
        };

      # Lightweight nix-darwin configuration contract (consumes modules/darwin cleanly while
      # preserving native macOS WindowServer; import self.darwinModules.default inside nix-darwin).
      mkDarwin = { system, hostName }:
        lib.evalModules {
          specialArgs = {
            inherit self;
            pkgs = nixpkgs.legacyPackages.${system};
          };
          modules = [
            ({ lib, ... }: {
              options = {
                networking.hostName = lib.mkOption { type = lib.types.str; default = hostName; };
                nix.settings = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
                environment.systemPackages = lib.mkOption { type = lib.types.listOf lib.types.package; default = [ ]; };
                launchd.user.agents = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
                system.stateVersion = lib.mkOption { type = lib.types.int; default = 5; };
              };
            })
            ./modules/darwin
          ];
        };
      evoSystem = mkNixos {
        system = "x86_64-linux";
        extraModules = [ ./hosts/evo ];
      };
      mkSiAtHomeHost = { hostName, hwModule }:
        mkNixos {
          system = "x86_64-linux";
          extraModules = [
            hwModule
            ({ lib, pkgs, ... }: {
              networking.hostName = lib.mkDefault hostName;
              system.stateVersion = "25.05";

              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;

              # Default root mount so the flake evaluates standalone; real
              # installs overlay their generated hardware-configuration.nix
              # or label the root filesystem `hanzo-root`.
              fileSystems."/" = lib.mkDefault {
                device = "/dev/disk/by-label/hanzo-root";
                fsType = "ext4";
              };
            })
          ];
        };
    in
    {
      # Reusable NixOS modules (preserving hanzo.grid from origin/main)
      nixosModules = {
        default = import ./modules/nixos/hanzo-os.nix;
        hanzo-os = import ./modules/nixos/hanzo-os.nix;
        headless = import ./modules/nixos/headless.nix;
        iso = import ./modules/nixos/iso.nix;
        common = import ./modules/common;
        grid = import ./node/grid.nix;
        hostHygiene = import ./node/host-hygiene.nix;
        memIoTuning = import ./node/mem-io-tuning.nix;
        accelerators = import ./node/accelerators.nix;
        nativeServices = import ./node/native-services.nix;
        node = import ./node/default.nix;
        siAtHome = ./node/si-at-home.nix;
        bc250 = ./node/hw-bc250.nix;
        rogAllyX = ./node/hw-rog-ally-x.nix;
        gamingPc = ./node/hw-gaming-pc.nix;
        hardware-nvidia = import ./hardware/nvidia;
        hardware-amd = import ./hardware/amd;
        hardware-intel = import ./hardware/intel;
        hardware-arm64 = import ./hardware/arm64;
      };

      # Portable Home Manager modules (Ubuntu, DGX OS, Arch, NixOS)
      homeManagerModules = {
        default = import ./modules/home-manager/hanzo-desktop.nix;
        hanzo-desktop = import ./modules/home-manager/hanzo-desktop.nix;
      };

      # nix-darwin module (preserves native macOS WindowServer)
      darwinModules = {
        default = import ./modules/darwin;
        hanzo-darwin = import ./modules/darwin;
      };

      # Native NixOS system targets (x86_64-linux & aarch64-linux)
      nixosConfigurations = {
        # Desktop NixOS (x86_64 & aarch64)
        hanzo-os = mkNixos {
          system = "x86_64-linux";
          extraModules = [ ./nixos/configuration.nix ];
        };
        hanzo-os-aarch64 = mkNixos {
          system = "aarch64-linux";
          extraModules = [
            ./nixos/configuration.nix
            ./hardware/arm64
          ];
        };

        # Headless Intelligence Node (no GUI; hanzod + grid + sandbox tooling)
        hanzo-os-headless = mkNixos {
          system = "x86_64-linux";
          extraModules = [
            ./modules/nixos/headless.nix
            {
              boot.loader.grub.devices = [ "nodev" ];
              fileSystems."/" = { device = "/dev/vda2"; fsType = "ext4"; };
            }
          ];
        };
        hanzo-os-headless-aarch64 = mkNixos {
          system = "aarch64-linux";
          extraModules = [
            ./modules/nixos/headless.nix
            ./hardware/arm64
            {
              boot.loader.grub.devices = [ "nodev" ];
              fileSystems."/" = { device = "/dev/vda2"; fsType = "ext4"; };
            }
          ];
        };

        # Generic editions (personal / business)
        hanzo-os-generic = mkNixos {
          system = "x86_64-linux";
          extraModules = [ ./hosts/generic ];
        };
        hanzo-os-business = mkNixos {
          system = "x86_64-linux";
          extraModules = [
            ./hosts/generic
            { hanzo.profile.edition = "business"; }
          ];
        };

        # Lab physical hardware profiles (EVO = first physical migration candidate; VAN = headless witness)
        evo = evoSystem;
        hanzo-os-evo = evoSystem;
        hanzo-os-van = mkNixos {
          system = "x86_64-linux";
          extraModules = [ ./hosts/van ];
        };

        # SI @ Home hardware targets (local private AI + leaderless Hanzo Mainnet AI Coin)
        hanzo-bc250 = mkSiAtHomeHost {
          hostName = "hanzo-bc250";
          hwModule = self.nixosModules.bc250;
        };
        hanzo-rog-ally-x = mkSiAtHomeHost {
          hostName = "hanzo-rog-ally-x";
          hwModule = self.nixosModules.rogAllyX;
        };
        hanzo-gaming-pc = mkSiAtHomeHost {
          hostName = "hanzo-gaming-pc";
          hwModule = self.nixosModules.gamingPc;
        };

        # Bootable NixOS ISO images (x86_64, aarch64, and dedicated SI @ Home hardware)
        hanzo-os-iso-x86_64 = mkNixos {
          system = "x86_64-linux";
          extraModules = [ ./modules/nixos/iso.nix ];
        };
        hanzo-os-iso-aarch64 = mkNixos {
          system = "aarch64-linux";
          extraModules = [
            ./modules/nixos/iso.nix
            ./hardware/arm64
          ];
        };
        hanzo-bc250-iso-x86_64 = mkNixos {
          system = "x86_64-linux";
          extraModules = [
            ({ lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-bc250.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-bc250";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-bc250-live";
              system.stateVersion = "25.05";
              boot.loader.systemd-boot.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-nixos.sh" = {
                source = ./installers/nixos/install.sh;
                mode = "0755";
              };
            })
          ];
        };
        hanzo-rog-ally-x-iso-x86_64 = mkNixos {
          system = "x86_64-linux";
          extraModules = [
            ({ lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-rog-ally-x.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-rog-ally-x";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-rog-ally-x-live";
              system.stateVersion = "25.05";
              boot.loader.grub.enable = lib.mkForce false;
              # linuxPackages_latest (6.18+) is newer than nixos-25.05's zfs-kernel;
              # installation-cd-minimal pulls ZFS by default, so disable it on the live ISO.
              boot.supportedFilesystems.zfs = lib.mkForce false;
              # hw-rog-ally-x enables NetworkManager, which conflicts with installation-cd-minimal's wpa_supplicant.
              networking.wireless.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-nixos.sh" = {
                source = ./installers/nixos/install.sh;
                mode = "0755";
              };
            })
          ];
        };
        hanzo-gaming-pc-iso-x86_64 = mkNixos {
          system = "x86_64-linux";
          extraModules = [
            ({ lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-gaming-pc.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-gaming-pc";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-gaming-pc-live";
              system.stateVersion = "25.05";
              boot.loader.grub.enable = lib.mkForce false;
              # hw-gaming-pc enables NetworkManager, which conflicts with installation-cd-minimal's wpa_supplicant.
              networking.wireless.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-nixos.sh" = {
                source = ./installers/nixos/install.sh;
                mode = "0755";
              };
            })
          ];
        };
      };

      # Portable Home Manager profiles (Ubuntu, DGX OS, NixOS, Generic)
      homeConfigurations = {
        hanzo = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./home/home.nix ];
        };
        hanzo-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./home/home.nix ];
        };
        hanzo-ubuntu = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/ubuntu ];
        };
        hanzo-ubuntu-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./hosts/ubuntu ];
        };
        hanzo-ubuntu-rocm = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/ubuntu/rocm.nix ];
        };
        hanzo-ubuntu-cuda = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/ubuntu/cuda.nix ];
        };
        hanzo-ubuntu-cuda-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./hosts/ubuntu/cuda.nix ];
        };
        hanzo-dgx = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./hosts/dgx ];
        };
        hanzo-dgx-x86_64 = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/dgx ];
        };
      };

      # macOS runtime/app configurations (preserves macOS WindowServer)
      darwinConfigurations = {
        hanzo-mac-arm64 = mkDarwin {
          system = "aarch64-darwin";
          hostName = "hanzo-mac-arm64";
        };
        hanzo-mac-x86_64 = mkDarwin {
          system = "x86_64-darwin";
          hostName = "hanzo-mac-x86_64";
        };
      };

      # Packages: Hanzo OS utilities + 99-app launchers + hanzod + sandbox & distroless OCI images
      packages = forLinux (system: pkgs:
        (import ./apps/packages { inherit pkgs; })
        // (import ./sandbox { inherit pkgs; })
        // (import ./distroless { pkgs = nixpkgs-distroless.legacyPackages.${system}; })
      ) // lib.genAttrs darwinSystems (system:
        let pkgs = nixpkgs.legacyPackages.${system}; in
        import ./apps/packages { inherit pkgs; }
      );

      devShells = forAll (system: pkgs: {
        default = pkgs.mkShell {
          packages = with pkgs; [
            git
            jq
            python3
            nixfmt-rfc-style
          ] ++ lib.optionals pkgs.stdenv.isLinux [ pkgs.skopeo ];
        };
      });

      formatter = forAll (system: pkgs: pkgs.nixfmt-rfc-style);

      checks = forLinux (system: pkgs:
        let
          hanzoPkgs = import ./apps/packages { inherit pkgs; };
        in
        {
          hanzo-os-cli = hanzoPkgs.hanzo-os;
          hanzo-app-launchers = hanzoPkgs.hanzo-app-launchers;
          hanzod = hanzoPkgs.hanzod;
          hanzo-theme = hanzoPkgs.hanzo-theme;
        }
      );
    };
}

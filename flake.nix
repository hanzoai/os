{
  description = "Hanzo OS — Declarative NixOS-based operating system for workstations, cluster nodes, microVMs, and sandboxes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.05";
    # The 25.11 channel carries OpenSSL 3.6.x (native NIST PQC: ML-KEM-512/768/1024,
    # ML-DSA-44/65/87, SLH-DSA) for the sovereign distroless container base
    # image family without perturbing the 25.05 system/Home Manager/sandbox pins.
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

      mkSystem = { system, extraModules ? [ ] }:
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
      evoSystem = mkSystem {
        system = "x86_64-linux";
        extraModules = [ ./hosts/evo ];
      };
      mkSiAtHomeHost = { hostName, hwModule }:
        mkSystem {
          system = "x86_64-linux";
          extraModules = [
            hwModule
            ({ config, lib, pkgs, ... }: {
              networking.hostName = lib.mkDefault hostName;
              system.stateVersion = "25.05";
              system.nixos = {
                distroName = lib.mkDefault "Hanzo OS";
                distroId = lib.mkDefault "hanzo";
                vendorName = lib.mkDefault "Hanzo AI";
                vendorId = lib.mkDefault "hanzo";
                extraOSReleaseArgs = {
                  VERSION = lib.mkDefault "${config.system.nixos.release} (Sovereign)";
                  VERSION_CODENAME = lib.mkDefault "sovereign";
                  PRETTY_NAME = lib.mkDefault "Hanzo OS ${config.system.nixos.release} (Sovereign)";
                  LOGO = lib.mkDefault "hanzo-os";
                  HOME_URL = lib.mkDefault "https://hanzo.ai/os";
                  VENDOR_URL = lib.mkDefault "https://hanzo.ai";
                  DOCUMENTATION_URL = lib.mkDefault "https://docs.hanzo.ai/os";
                  SUPPORT_URL = lib.mkDefault "https://hanzo.ai/support";
                };
              };
              boot.loader.grub.configurationName = lib.mkDefault "Hanzo OS";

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
      # Reusable Hanzo OS system modules (preserving hanzo.grid from origin/main)
      nixosModules = {
        default = import ./modules/system/hanzo-os.nix;
        hanzo-os = import ./modules/system/hanzo-os.nix;
        headless = import ./modules/system/headless.nix;
        clusterVm = import ./modules/system/cluster-vm.nix;
        perfIo = import ./modules/system/perf-io.nix;
        iso = import ./modules/system/iso.nix;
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

      # Portable Home Manager modules (Linux overlay, DGX OS, native Hanzo OS)
      homeManagerModules = {
        default = import ./modules/home-manager/hanzo-desktop.nix;
        hanzo-desktop = import ./modules/home-manager/hanzo-desktop.nix;
      };

      # nix-darwin module (preserves native macOS WindowServer)
      darwinModules = {
        default = import ./modules/darwin;
        hanzo-darwin = import ./modules/darwin;
      };

      # Native Hanzo OS system targets (x86_64-linux & aarch64-linux)
      nixosConfigurations = {
        # Desktop Hanzo OS (x86_64 & aarch64)
        hanzo-os = mkSystem {
          system = "x86_64-linux";
          extraModules = [ ./system/configuration.nix ];
        };
        hanzo-os-aarch64 = mkSystem {
          system = "aarch64-linux";
          extraModules = [
            ./system/configuration.nix
            ./hardware/arm64
          ];
        };

        # Headless Intelligence Node (no GUI; hanzod + grid + sandbox tooling)
        hanzo-os-headless = mkSystem {
          system = "x86_64-linux";
          extraModules = [
            ./modules/system/headless.nix
            {
              boot.loader.grub.devices = [ "nodev" ];
              fileSystems."/" = { device = "/dev/vda2"; fsType = "ext4"; };
            }
          ];
        };
        hanzo-os-headless-aarch64 = mkSystem {
          system = "aarch64-linux";
          extraModules = [
            ./modules/system/headless.nix
            ./hardware/arm64
            {
              boot.loader.grub.devices = [ "nodev" ];
              fileSystems."/" = { device = "/dev/vda2"; fsType = "ext4"; };
            }
          ];
        };

        # Native Hanzo OS cluster-node VM guest images for hanzo-vm (replaces Debian guests on dgx/evo/van)
        hanzo-os-cluster-vm-x86_64 = mkSystem {
          system = "x86_64-linux";
          extraModules = [ ./modules/system/cluster-vm.nix ];
        };
        hanzo-os-cluster-vm-aarch64 = mkSystem {
          system = "aarch64-linux";
          extraModules = [
            ./modules/system/cluster-vm.nix
            ./hardware/arm64
          ];
        };

        # Generic editions (personal / business)
        hanzo-os-generic = mkSystem {
          system = "x86_64-linux";
          extraModules = [ ./hosts/generic ];
        };
        hanzo-os-business = mkSystem {
          system = "x86_64-linux";
          extraModules = [
            ./hosts/generic
            { hanzo.profile.edition = "business"; }
          ];
        };

        # Lab physical hardware profiles (EVO = first physical migration candidate; VAN = headless witness)
        evo = evoSystem;
        hanzo-os-evo = evoSystem;
        hanzo-os-van = mkSystem {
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

        # Bootable Hanzo OS ISO images (x86_64, aarch64, and dedicated SI @ Home hardware)
        hanzo-os-iso-x86_64 = mkSystem {
          system = "x86_64-linux";
          extraModules = [ ./modules/system/iso.nix ];
        };
        hanzo-os-iso-aarch64 = mkSystem {
          system = "aarch64-linux";
          extraModules = [
            ./modules/system/iso.nix
            ./hardware/arm64
          ];
        };
        hanzo-bc250-iso-x86_64 = mkSystem {
          system = "x86_64-linux";
          extraModules = [
            ({ config, lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-bc250.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-bc250";
              isoImage.volumeID = lib.mkForce "hanzo-bc250-${config.system.nixos.release}-x86_64";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-bc250-live";
              system.stateVersion = "25.05";
              system.nixos = {
                distroName = lib.mkForce "Hanzo OS";
                distroId = lib.mkForce "hanzo";
                vendorName = lib.mkForce "Hanzo AI";
                vendorId = lib.mkForce "hanzo";
                variantName = lib.mkDefault "Hanzo OS BC-250 Live";
                variant_id = lib.mkDefault "bc250-live";
                extraOSReleaseArgs = {
                  VERSION = lib.mkForce "${config.system.nixos.release} (Sovereign)";
                  VERSION_CODENAME = lib.mkForce "sovereign";
                  PRETTY_NAME = lib.mkForce "Hanzo OS ${config.system.nixos.release} (Sovereign)";
                  LOGO = lib.mkForce "hanzo-os";
                  HOME_URL = lib.mkForce "https://hanzo.ai/os";
                  VENDOR_URL = lib.mkForce "https://hanzo.ai";
                  DOCUMENTATION_URL = lib.mkForce "https://docs.hanzo.ai/os";
                  SUPPORT_URL = lib.mkForce "https://hanzo.ai/support";
                };
              };
              boot.loader.systemd-boot.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-hanzo-os.sh" = {
                source = ./installers/native/install.sh;
                mode = "0755";
              };
            })
          ];
        };
        hanzo-rog-ally-x-iso-x86_64 = mkSystem {
          system = "x86_64-linux";
          extraModules = [
            ({ config, lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-rog-ally-x.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-rog-ally-x";
              isoImage.volumeID = lib.mkForce "hanzo-ally-x-${config.system.nixos.release}-x86_64";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-rog-ally-x-live";
              system.stateVersion = "25.05";
              system.nixos = {
                distroName = lib.mkForce "Hanzo OS";
                distroId = lib.mkForce "hanzo";
                vendorName = lib.mkForce "Hanzo AI";
                vendorId = lib.mkForce "hanzo";
                variantName = lib.mkDefault "Hanzo OS ROG Ally X Live";
                variant_id = lib.mkDefault "rog-ally-x-live";
                extraOSReleaseArgs = {
                  VERSION = lib.mkForce "${config.system.nixos.release} (Sovereign)";
                  VERSION_CODENAME = lib.mkForce "sovereign";
                  PRETTY_NAME = lib.mkForce "Hanzo OS ${config.system.nixos.release} (Sovereign)";
                  LOGO = lib.mkForce "hanzo-os";
                  HOME_URL = lib.mkForce "https://hanzo.ai/os";
                  VENDOR_URL = lib.mkForce "https://hanzo.ai";
                  DOCUMENTATION_URL = lib.mkForce "https://docs.hanzo.ai/os";
                  SUPPORT_URL = lib.mkForce "https://hanzo.ai/support";
                };
              };
              boot.loader.grub.enable = lib.mkForce false;
              # linuxPackages_latest (6.18+) is newer than the pinned 25.05 zfs-kernel;
              # installation-cd-minimal pulls ZFS by default, so disable it on the live ISO.
              boot.supportedFilesystems.zfs = lib.mkForce false;
              # hw-rog-ally-x enables NetworkManager, which conflicts with installation-cd-minimal's wpa_supplicant.
              networking.wireless.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-hanzo-os.sh" = {
                source = ./installers/native/install.sh;
                mode = "0755";
              };
            })
          ];
        };
        hanzo-gaming-pc-iso-x86_64 = mkSystem {
          system = "x86_64-linux";
          extraModules = [
            ({ config, lib, pkgs, modulesPath, ... }: {
              imports = [
                "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
                ./node/hw-gaming-pc.nix
              ];
              isoImage.isoBaseName = lib.mkForce "hanzo-gaming-pc";
              isoImage.volumeID = lib.mkForce "hanzo-gaming-${config.system.nixos.release}-x86_64";
              isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";
              networking.hostName = lib.mkForce "hanzo-gaming-pc-live";
              system.stateVersion = "25.05";
              system.nixos = {
                distroName = lib.mkForce "Hanzo OS";
                distroId = lib.mkForce "hanzo";
                vendorName = lib.mkForce "Hanzo AI";
                vendorId = lib.mkForce "hanzo";
                variantName = lib.mkDefault "Hanzo OS Gaming PC Live";
                variant_id = lib.mkDefault "gaming-pc-live";
                extraOSReleaseArgs = {
                  VERSION = lib.mkForce "${config.system.nixos.release} (Sovereign)";
                  VERSION_CODENAME = lib.mkForce "sovereign";
                  PRETTY_NAME = lib.mkForce "Hanzo OS ${config.system.nixos.release} (Sovereign)";
                  LOGO = lib.mkForce "hanzo-os";
                  HOME_URL = lib.mkForce "https://hanzo.ai/os";
                  VENDOR_URL = lib.mkForce "https://hanzo.ai";
                  DOCUMENTATION_URL = lib.mkForce "https://docs.hanzo.ai/os";
                  SUPPORT_URL = lib.mkForce "https://hanzo.ai/support";
                };
              };
              boot.loader.grub.enable = lib.mkForce false;
              # hw-gaming-pc enables NetworkManager, which conflicts with installation-cd-minimal's wpa_supplicant.
              networking.wireless.enable = lib.mkForce false;
              hanzo.siAtHome.hanzodPackage = lib.mkDefault (import ./apps/packages { inherit pkgs; }).hanzod;
              environment.etc."hanzo/install-hanzo-os.sh" = {
                source = ./installers/native/install.sh;
                mode = "0755";
              };
            })
          ];
        };
      };

      # Portable Home Manager profiles (Linux overlay, DGX OS, native Hanzo OS, Generic)
      homeConfigurations = {
        hanzo = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./home/home.nix ];
        };
        hanzo-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./home/home.nix ];
        };
        hanzo-linux = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/linux ];
        };
        hanzo-linux-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./hosts/linux ];
        };
        hanzo-linux-rocm = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/linux/rocm.nix ];
        };
        hanzo-linux-cuda = mkHome {
          system = "x86_64-linux";
          extraModules = [ ./hosts/linux/cuda.nix ];
        };
        hanzo-linux-cuda-aarch64 = mkHome {
          system = "aarch64-linux";
          extraModules = [ ./hosts/linux/cuda.nix ];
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

      # Packages: Hanzo OS utilities + 99-app launchers + hanzod + cluster-vm rootfs + unified runner/sandbox & distroless OCI images
      packages = forLinux (system: pkgs:
        let
          clusterVmCfg =
            if system == "aarch64-linux"
            then self.nixosConfigurations.hanzo-os-cluster-vm-aarch64
            else self.nixosConfigurations.hanzo-os-cluster-vm-x86_64;
          sandboxImages = import ./sandbox { inherit pkgs; };
        in
        (import ./apps/packages { inherit pkgs; })
        // sandboxImages
        // (import ./distroless { pkgs = nixpkgs-distroless.legacyPackages.${system}; })
        // {
          runner = sandboxImages.runner;
          hanzo-os-runner = sandboxImages.hanzo-os-runner;
          hanzo-os-cluster-vm = clusterVmCfg.config.system.build.hanzoVmBundle;
          hanzo-os-cluster-vm-rootfs = clusterVmCfg.config.system.build.hanzoVmRootfs;
        }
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
          tools = import ./sandbox/tools.nix { inherit pkgs; };
        in
        {
          inherit (tools) compiler cache runnerBun tsgo;
          hanzo-os-cli = hanzoPkgs.hanzo-os;
          hanzo-app-launchers = hanzoPkgs.hanzo-app-launchers;
          hanzod = hanzoPkgs.hanzod;
          hanzo-theme = hanzoPkgs.hanzo-theme;
        }
      );
    };
}

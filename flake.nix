{
  description = "tinc Rust rewrite";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    crane.url = "github:ipetkov/crane";
  };

  outputs =
    {
      self,
      nixpkgs,
      crane,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
        "riscv64-linux"
      ];
      eachSystem = f: nixpkgs.lib.genAttrs systems (system: f system nixpkgs.legacyPackages.${system});
      # Subsets of `systems`, for outputs that only some systems have.
      # The Android app is built on x86_64-linux only.
      androidSystems = [ "x86_64-linux" ];
      # The architectures that Home Assistant supports.
      homeAssistantSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      # `// onlyOn subset system { ... }` adds the attributes on the
      # systems of `subset`.
      onlyOn = subset: system: nixpkgs.lib.optionalAttrs (builtins.elem system subset);
      # androidenv needs the unfree SDK license accepted.
      androidPkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config = {
            allowUnfree = true;
            android_sdk.accept_license = true;
          };
        };
      # Not a flake input, users of tincr need none of it.
      # Update with: nix flake update --flake ./nix/android
      fenixFor =
        system:
        let
          inherit ((nixpkgs.lib.importJSON ./nix/android/flake.lock).nodes.fenix) locked;
          src = fetchTarball {
            url = "https://github.com/${locked.owner}/${locked.repo}/archive/${locked.rev}.tar.gz";
            sha256 = locked.narHash;
          };
        in
        import src {
          inherit system;
          pkgs = nixpkgs.legacyPackages.${system};
        };
      treefmt = eachSystem (_: pkgs: pkgs.treefmt.withConfig ./nix/treefmt.nix);
    in
    {
      packages = eachSystem (
        system: pkgs:
        {
          default = self.packages.${system}.tincd;
          kat-vectors = pkgs.callPackage ./nix/kat-vectors.nix { };
          kat-graph = pkgs.callPackage ./nix/kat-graph.nix { };
          kat-checksum = pkgs.callPackage ./nix/kat-checksum.nix { };
          kat-node-id = pkgs.callPackage ./nix/kat-node-id.nix { };
          tincd-c = pkgs.callPackage ./nix/tincd-c.nix { };
          tincd = pkgs.callPackage ./nix/tincd.nix {
            craneLib = crane.mkLib pkgs;
            tincd-c = self.packages.${system}.tincd-c;
          };
          # Pre-Haswell x86_64 (no AVX2). See baselineCpu in tincd.nix.
          tincd-compat = self.packages.${system}.tincd.override { baselineCpu = true; };
        }
        // onlyOn homeAssistantSystems system {
          # Image of the Home Assistant app in homeassistant/tincr. Such
          # devices include Atom boxes, so x86_64 gets the build without
          # the AVX2 floor.
          ha-app-image = pkgs.callPackage ./nix/ha-app.nix {
            tincd =
              self.packages.${system}.${if pkgs.stdenv.hostPlatform.isx86_64 then "tincd-compat" else "tincd"};
          };
        }
        // onlyOn androidSystems system {
          tincd-android =
            let
              pkgs' = androidPkgsFor system;
            in
            pkgs'.callPackage ./nix/tincd-android.nix {
              craneLib = crane.mkLib pkgs';
              fenix = fenixFor system;
            };
          tincd-android-x86_64 = self.packages.${system}.tincd-android.override {
            target = "x86_64-linux-android";
          };
          tincr-app = (androidPkgsFor system).callPackage ./nix/android-app.nix {
            inherit (self.packages.${system}) tincd-android;
          };
          tincr-app-release = self.packages.${system}.tincr-app.override { release = true; };
        }
      );

      devShells = eachSystem (
        system: pkgs:
        {
          default = pkgs.callPackage ./nix/devshell.nix {
            inherit (self.packages.${system}) tincd-c;
          };
          fuzz = pkgs.callPackage ./nix/fuzz-shell.nix { };
        }
        // onlyOn androidSystems system {
          android = (androidPkgsFor system).callPackage ./nix/devshell-android.nix {
            fenix = fenixFor system;
          };
        }
      );

      # VM tests are Linux-only; runNixOSTest boots qemu.
      checks = eachSystem (
        system: pkgs:
        let
          inherit (self.packages.${system}) tincd tincd-c;
        in
        {
          formatting = treefmt.${system}.check self;
          inherit tincd;
          tincd-test = tincd.tests;
          clippy = tincd.clippy;
        }
        // onlyOn androidSystems system {
          inherit (self.packages.${system})
            tincd-android
            tincd-android-x86_64
            tincr-app
            tincr-app-release
            ;
          android-mesh = (androidPkgsFor system).callPackage ./nix/android-mesh-check.nix {
            inherit (self.packages.${system}) tincr-app;
          };
        }
        // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          # Rust↔Rust under upstream services.tinc.
          nixos-tinc = pkgs.callPackage ./nix/nixos-test.nix { inherit tincd; };
          # Rust↔C deployment-level wire compat.
          nixos-tinc-crossimpl = pkgs.callPackage ./nix/nixos-test.nix { inherit tincd tincd-c; };
          nixos-tinc-auth = pkgs.callPackage ./nix/nixos-test-auth.nix { inherit tincd; };
          nixos-tinc-auth-container = pkgs.callPackage ./nix/nixos-test-auth-container.nix { inherit tincd; };
          nixos-tinc-authelia = pkgs.callPackage ./nix/nixos-test-authelia.nix { inherit tincd; };
          nixos-tinc-nat = pkgs.callPackage ./nix/nixos-test-nat.nix { inherit tincd; };
          nixos-tinc-systemd = pkgs.callPackage ./nix/nixos-test-systemd.nix { inherit tincd; };
          nixos-tincr = pkgs.callPackage ./nix/nixos-test-tincr.nix {
            inherit tincd;
            tincrModule = self.nixosModules.tincr;
          };
        }
        // onlyOn homeAssistantSystems system {
          nixos-ha-app = pkgs.callPackage ./nix/nixos-test-ha-app.nix {
            inherit tincd;
            image = self.packages.${system}.ha-app-image;
          };
        }
      );

      formatter = treefmt;

      # Read by nixbot. Not a flake input, users of tincr need none of it.
      herculesCI =
        { primaryRepo, ... }:
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          nixbot = fetchTarball {
            url = "https://github.com/Mic92/nixbot/archive/21b4bfd2c669e576d98c4ebe7587671d1c4c59fc.tar.gz";
            sha256 = "sha256-KapD+CB0ot7jPfP1W6IwdEYjGKacsDql4JA1KuJmvWQ=";
          };
          tag = primaryRepo.tag or null;
          inherit ((import "${nixbot}/nix/lib.nix").effects { inherit pkgs; }) mkEffect;
        in
        {
          onPush.default.outputs.effects =
            nixpkgs.lib.optionalAttrs (tag != null && nixpkgs.lib.hasPrefix "v" tag)
              {
                android-publish = pkgs.callPackage ./nix/android-publish {
                  inherit mkEffect tag;
                  release = self.packages.x86_64-linux.tincr-app-release;
                };
                ha-app-publish = pkgs.callPackage ./nix/ha-app-publish {
                  inherit mkEffect tag;
                  images = map (system: self.packages.${system}.ha-app-image) homeAssistantSystems;
                };
              };
        };

      nixosModules.tincr = nixpkgs.lib.modules.importApply ./nix/module.nix { inherit crane; };
      darwinModules.tincr = nixpkgs.lib.modules.importApply ./nix/darwin-module.nix { inherit crane; };
    };
}

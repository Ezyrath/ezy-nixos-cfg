# /etc/nixos/flake.nix
{
  description = "ezyrath NixOS configuration";

  inputs = {
    nixpkgs.url = "github:Nixos/nixpkgs/nixos-unstable";
    nixpkgs-stable.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-fast.url = "github:NixOS/nixpkgs";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-facter = {
      url = "github:numtide/nixos-facter-modules";
      #inputs.nixpkgs.follows = "nixpkgs";
    };

    impermanence = {
      url = "github:nix-community/impermanence";
      #inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak = {
      url = "github:gmodena/nix-flatpak";
      #inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-citizen = {
      url = "github:LovingMelody/nix-citizen";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    ezy-tools = {
      url = "github:Ezyrath/ezy-tools";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs: let
    makeSystem = import ./lib/makeSystem.nix inputs;
    # absolute path to the repo checkout on the target machine, needed to
    # read gitignored secrets files with --impure
    repoRoot = /etc/nixos;
  in {
    nixosConfigurations = {
      # --- workstations ---
      ezy001wks = makeSystem {
        hostname = "ezy001wks";
        version = "25.11";
        boot = ./boot/secure-boot.nix;
        sopsSecrets = repoRoot + "/secrets/workstation.yaml";
        disk = ./disk/nvme.nix;
        withSSH = false;
        withGraphic = true;
        #withAMD = true;

        extraConfig = {pkgs, ...}: let
          # Ryzen 9 9950X3D CCD0 (96 MB 3D V-Cache): cores 0-7 and SMT siblings 16-23
          x3dCores = "0-7,16-23";
          x3dProtonEnv = {
            PROTON_CPU_TOPOLOGY = "16:0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23";
            WINE_CPU_TOPOLOGY = "16:0,1,2,3,4,5,6,7,16,17,18,19,20,21,22,23";
          };
        in {
          # Disable amdgpu runtime PM (BACO) on desktop with Ryzen iGPU + Radeon dGPU
          # to prevent DisplayPort hotplug/wake failure when the monitor is turned off.
          boot.kernelParams = ["amdgpu.runpm=0"];

          # Pin Proton/Wine games inside Flatpak launchers to 3D V-Cache CCD0
          # (taskset cannot cross flatpak-portal / Pressure Vessel sub-sandboxes).
          services.flatpak.overrides = {
            "com.valvesoftware.Steam".Environment = x3dProtonEnv;
            "com.heroicgameslauncher.hgl".Environment = x3dProtonEnv;
            "com.epicgames.eglv2".Environment = x3dProtonEnv;
            "com.hypixel.HytaleLauncher".Environment = x3dProtonEnv;
            "com.github.Matoking.protontricks".Environment = x3dProtonEnv;
            "io.github.ebkr.r2modman".Environment = x3dProtonEnv;
          };

          programs = {
            # Pin GameMode clients (native Linux games, PrismLauncher, Heroic, RSI Launcher)
            # to 3D V-Cache CCD0 and ignore Ryzen iGPU power sensor for CPU governor selection.
            gamemode.settings = {
              general.igpu_power_threshold = -1;
              cpu.pin_cores = x3dCores;
            };

            # Pin native Star Citizen (nix-citizen / lug-wine-bin, which lacks WINE_CPU_TOPOLOGY)
            # and its wineserver threads to 3D V-Cache CCD0.
            rsi-launcher.preCommands = ''
              ${pkgs.util-linux}/bin/taskset -pc ${x3dCores} $$ >/dev/null || true
              for pid in $(${pkgs.procps}/bin/pgrep -u "$USER" wineserver 2>/dev/null); do
                ${pkgs.util-linux}/bin/taskset -apc ${x3dCores} "$pid" >/dev/null || true
              done
            '';
          };
        };
      };

      ezy002wks = makeSystem {
        hostname = "ezy002wks";
        version = "25.11";
        sopsSecrets = repoRoot + "/secrets/workstation.yaml";
        disk = ./disk/nvme.nix;
        authorizedKeys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILBev7axXZTXvx4x1r6rNVnhhQtS6gq7eTDlpFOKhJpX ezyrath@ezy002wks"
        ];
        withSSH = false;
        withGraphic = true;
        withNVIDIA = true;
      };

      # --- servers ---
      ezy001srv = makeSystem {
        hostname = "ezy001srv";
        version = "25.11";
        sopsSecrets = repoRoot + "/secrets/server.yaml";
        disk = ./disk/nvme-raid1.nix;
        authorizedKeys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMF0LY7nv3FuJzI0w1tYOg5hsj6J6GNPgXhwVe3reZHx ezy001srv"
        ];

        withK0s = true;

        extraConfig = {
          services.k0s = {
            enable = true;
            role = "controller+worker";
            clusterName = "k8s.ezyrium.com";
            ha = {
              vipv6 = "fd01::10/16";
              vipInterface = "enp7s0";
              publicInterface = "enp6s0";
              nodes = {
                ezy001srv.ipv6 = "fd01::100";
                #ezy002srv.ipv6 = "fd01::101";
                #ezy003srv.ipv6 = "fd01::102";

                # --- WARNING ---
                # IF add a new node, add is the spf domain record for mail !!!
                # --- WARNING ---
              };
            };
            oidc = {
              issuerUrl = "https://auth.ezyrium.com/realms/master";
              clientId = "kubernetes";
            };
            network = {
              ipv6 = "fd01::100/16";
              extraTCPPublicPorts = [
                "6443"
              ];
            };
          };
        };
      };
    };
  };
}

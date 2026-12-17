{
  description = "DevOps Templates";
  inputs.nixpkgs.url = "github:cachix/devenv-nixpkgs/rolling";
  inputs.flake-utils.url = "github:numtide/flake-utils";
  inputs.agenix-rekey = {
    url = "github:oddlama/agenix-rekey";
    inputs.nixpkgs.follows = "nixpkgs";
  };
  # Third-party agent skills installed by lib.mkSkillScripts.
  inputs.hashicorp-agent-skills = {
    url = "github:hashicorp/agent-skills";
    flake = false;
  };
  inputs.awesome-copilot = {
    url = "github:github/awesome-copilot";
    flake = false;
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      agenix-rekey,
      hashicorp-agent-skills,
      awesome-copilot,
    }:
    {
      lib = import ./nix/lib/nixos.nix { inherit hashicorp-agent-skills awesome-copilot; };

      apps = import ./nix/apps/apps.nix { inherit nixpkgs self flake-utils; };

      packages = flake-utils.lib.eachDefaultSystemMap (
        system:
        let
          backupManager = import ./nix/lib/backup-manager.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit (nixpkgs) lib;
          };
        in
        {
          pull-backup = backupManager.pullBackup;
          pull-db = backupManager.pullDb;
          openbao-generate-root =
            nixpkgs.legacyPackages.${system}.callPackage ./nix/pkgs/openbao-generate-root.nix
              { };
        }
      );

      agenix-rekey = import ./nix/lib/agenix-rekey.nix { inherit self agenix-rekey; };

      devShells = flake-utils.lib.eachDefaultSystemMap (system: {
        default = import ./nix/lib/devshell.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          agenix-rekey = agenix-rekey.packages.${system}.default;
        };
      });

      nixosModules = {
        default = {
          imports = [
            (import ./nix/utils/util.nix { })
            ./nix/services/nixos.nix
            ./nix/app-services/nixos.nix
            ./nix/monitoring/nixos.nix
          ];
        };
      };

      templates = {
        wp-base = {
          path = ./app-templates/braavos-base;
          description = "A wordpress braavos-base template using Nix flake and Devenv.";
        };

        wp-flake = {
          path = ./app-templates/wp-project;
          description = "A wordpress template using Nix flake and Devenv.";
        };
      };
    };
}

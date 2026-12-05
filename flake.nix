{
  description = "Experimental CachyOS-signed EAC Linux v2 boot path for NixOS";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      vendor = import ./packages { inherit pkgs; inherit (pkgs) lib; };
    in {
      nixosModules.default = import ./modules;
      nixosModules.update = import ./modules/update.nix;
      packages.${system} = {
        inherit (vendor) ca kernel boot nvidiaModules espTool;
        default = vendor.kernel;
      };
      apps.${system}.update = {
        type = "app";
        program = pkgs.lib.getExe (pkgs.writeShellApplication {
          name = "eac-nix-update";
          runtimeInputs = with pkgs; [ python3 gnupg libarchive zstd openssl kmod sbsigntool ];
          text = ''
            exec python3 ${./scripts/update.py} "$@"
          '';
        });
      };
      checks.${system} = import ./tests { inherit pkgs nixpkgs vendor; };
    };
}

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
      checks.${system} = import ./tests { inherit pkgs nixpkgs vendor; };
      devShells.${system}.update = pkgs.mkShellNoCC {
        packages = with pkgs; [ curl gnupg libarchive python3 zstd ];
      };
    };
}

{ pkgs, nixpkgs, vendor }:
let
  evaluate = extra: (nixpkgs.lib.nixosSystem {
    system = pkgs.system;
    modules = [
      ../modules
      {
        system.stateVersion = "26.11";
        nixpkgs.config.allowUnfree = true;
        fileSystems."/" = { device = "/dev/vda"; fsType = "ext4"; };
        boot.loader.grub.enable = false;
      }
      extra
    ];
  }).config;
  disabled = evaluate { };
  amd = evaluate { programs.eac-nix.enable = true; };
  nvidia = evaluate {
    programs.eac-nix = { enable = true; nvidia.enable = true; };
    hardware.graphics = { enable = true; enable32Bit = true; };
  };
in
{
  module =
    assert !(disabled.system.build ? eacEspTool);
    assert !(disabled.systemd.sockets ? easyanticheat_eos);
    assert amd.boot.kernelPackages.kernel.modDirVersion == "7.3.7-2-cachyos-eac";
    assert amd.systemd.sockets ? easyanticheat_eos;
    assert nvidia.hardware.nvidia.package.version == "620.85.02";
    assert nvidia.hardware.nvidia.package.open == vendor.nvidiaModules;
    assert builtins.deepSeq [
      disabled.system.build.toplevel.drvPath
      amd.system.build.toplevel.drvPath
      nvidia.system.build.toplevel.drvPath
    ] true;
    pkgs.runCommand "eac-nix-module-check" { } "touch $out";
  signed-kernel = vendor.kernel;
  signed-boot = vendor.boot;
  signed-nvidia = vendor.nvidiaModules;
}

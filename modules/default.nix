{ config, lib, pkgs, ... }:
let
  cfg = config.programs.eac-nix;
  vendor = import ../packages { inherit pkgs lib; };
  deploy = pkgs.writeShellApplication {
    name = "eac-nix-esp";
    runtimeInputs = with pkgs; [ coreutils diffutils util-linux sbsigntool ];
    text = ''
      export EAC_NIX_CERT=${vendor.ca}/cachyos-eac-ca.crt
      export EAC_NIX_LOADER=${vendor.boot}/systemd-bootx64.efi
      ${builtins.readFile ../scripts/esp.sh}
    '';
  };
in
{
  options.programs.eac-nix = {
    enable = lib.mkEnableOption "the separate CachyOS EAC boot configuration";
    nvidia.enable = lib.mkEnableOption "CachyOS-signed NVIDIA open modules and matching userspace";
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        {
          assertion = pkgs.stdenv.hostPlatform.system == "x86_64-linux";
          message = "eac-nix requires x86_64 UEFI.";
        }
        {
          assertion = config.boot.initrd.secrets == { };
          message = "eac-nix uses an external initrd on the ESP. Initrd secrets are unsupported.";
        }
        {
          assertion = lib.all (package: cfg.nvidia.enable && package == vendor.nvidiaModules)
            config.boot.extraModulePackages;
          message = "eac-nix supports only its bundled, signed external kernel modules.";
        }
        {
          assertion = !(builtins.elem "nvidia" config.services.xserver.videoDrivers) || cfg.nvidia.enable;
          message = "Enable programs.eac-nix.nvidia.enable with the NVIDIA driver.";
        }
      ];

      boot.loader.grub.enable = lib.mkForce false;
      boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.initrd.allowMissingModules = true;
      boot.kernelPackages = lib.mkForce (pkgs.linuxPackagesFor vendor.kernel);
      boot.kernelParams = lib.mkAfter [
        "lockdown=integrity"
        "module.sig_enforce=1"
        "intel_iommu=on"
        "iommu.passthrough=0"
        "sysctl.kernel.kexec_load_disabled=1"
      ];
      security.lsm = lib.mkForce [ "landlock" "lockdown" "yama" "integrity" "bpf" ];
      system.build.eacEspTool = deploy;
      system.build.installBootLoader = lib.mkForce (pkgs.writeShellScript "manual-eac-deployment" ''
        echo "Deploy this EAC closure using eac-nix-esp from the normal system." >&2
        exit 1
      '');
      system.nixos.tags = [ "eac" ];
    }
    (import ./service.nix { inherit lib pkgs; })
    (lib.mkIf cfg.nvidia.enable {
      services.xserver.videoDrivers = [ "nvidia" ];
      system.modulesTree = lib.mkForce [ vendor.nvidiaModulesTree ];
      hardware.nvidia = {
        open = lib.mkForce true;
        package = lib.mkForce vendor.nvidiaDriver;
        nvidiaSettings = lib.mkForce false;
        nvidiaPersistenced = lib.mkForce false;
      };
    })
  ]);
}

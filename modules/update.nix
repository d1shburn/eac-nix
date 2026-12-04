{ config, lib, pkgs, ... }:
let
  cfg = config.programs.eac-nix.update;
  esp = config.boot.loader.efi.efiSysMountPoint;
  target = "path:${toString cfg.flake}#nixosConfigurations.${cfg.configuration}.config.system.build";
  update = pkgs.writeShellApplication {
    name = "eac-nix-update";
    runtimeInputs = [ pkgs.coreutils config.nix.package ];
    text = ''
      work=$(mktemp -d)
      trap 'rm -rf -- "$work"' EXIT
      nix build --no-update-lock-file --max-jobs 1 --cores 2 \
        --out-link "$work/system" ${lib.escapeShellArg "${target}.toplevel"}
      nix build --no-update-lock-file --max-jobs 1 --cores 2 \
        --out-link "$work/tool" ${lib.escapeShellArg "${target}.eacEspTool"}
      "$work/tool/bin/eac-nix-esp" install ${lib.escapeShellArg esp} "$work/system"
    '';
  };
  bootNext = pkgs.writeShellApplication {
    name = "eac-nix-boot-next";
    runtimeInputs = with pkgs; [ efibootmgr util-linux ];
    text = ''
      esp=${lib.escapeShellArg esp}
      ${builtins.readFile ../scripts/boot-next.sh}
    '';
  };
in {
  options.programs.eac-nix.update = {
    enable = lib.mkEnableOption "building and publishing EAC after ordinary NixOS activation";
    flake = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Immutable host flake source, normally self.outPath.";
    };
    configuration = lib.mkOption {
      type = lib.types.strMatching "[a-zA-Z0-9_-]+";
      default = "nixos-eac";
      description = "Name of the separate EAC NixOS configuration.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = cfg.flake != null && lib.hasPrefix "${builtins.storeDir}/" (toString cfg.flake);
      message = "Set programs.eac-nix.update.flake to the host flake's self.outPath.";
    }];

    environment.systemPackages = [ bootNext ];

    systemd.services.eac-nix-update = {
      description = "Build and publish the separate EAC boot configuration";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" "nix-daemon.socket" ];
      requires = [ "nix-daemon.socket" ];
      unitConfig.RequiresMountsFor = esp;
      serviceConfig = {
        Type = "exec";
        RemainAfterExit = true;
        ExecStart = lib.getExe update;
      };
    };
  };
}

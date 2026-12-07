{ config, lib, pkgs, ... }:
let
  cfg = config.programs.eac-nix.update;
  esp = config.boot.loader.efi.efiSysMountPoint;
  target = "path:${toString cfg.flake}#nixosConfigurations.${cfg.configuration}.config.system.build.toplevel";
  runtimeDir = "eac-nix-update";
  statusFile = "/run/${runtimeDir}/status";
  bootNext = pkgs.writeShellApplication {
    name = "eac-nix-boot-next";
    runtimeInputs = with pkgs; [ efibootmgr util-linux ];
    text = ''
      esp=${lib.escapeShellArg esp}
      ${builtins.readFile ../scripts/boot-next.sh}
    '';
  };
  update = pkgs.writeShellApplication {
    name = "eac-nix-update";
    runtimeInputs = [ pkgs.coreutils config.nix.package ];
    text = ''
      status_file=${statusFile}
      report() {
        if ! { printf '%s\n' "$1" > "$status_file.tmp" &&
          chmod 0644 "$status_file.tmp" &&
          mv -fT -- "$status_file.tmp" "$status_file"; }; then
          printf 'Could not publish the EAC update status.\n' >&2
        fi
      }

      work=$(mktemp -d)
      result=failed
      trap 'report "$result"; rm -rf -- "$work"' EXIT
      trap 'exit 143' TERM
      report building
      nix build --no-update-lock-file --max-jobs 1 --cores 2 \
        --out-link "$work/system" ${lib.escapeShellArg target}
      "$work/system/eac-nix-esp" install ${lib.escapeShellArg esp} "$work/system"
      ${lib.optionalString cfg.registerBootEntry ''
        result=firmware-failed
        ${lib.getExe bootNext} --register
      ''}
      result=ready
    '';
  };
  notify = pkgs.writeShellApplication {
    name = "eac-nix-notify";
    runtimeInputs = with pkgs; [ coreutils libnotify ];
    text = ''
      status_file=${statusFile}
      ${builtins.readFile ../scripts/update-notify.sh}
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
    registerBootEntry = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Register the signed EAC loader in the UEFI boot menu after publication, preserving the firmware boot order.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = cfg.flake != null && lib.hasPrefix "${builtins.storeDir}/" (toString cfg.flake);
      message = "Set programs.eac-nix.update.flake to the host flake's self.outPath.";
    }];

    environment.systemPackages = [ bootNext ];

    systemd.user.paths.eac-nix-notify = {
      description = "Watch for EAC Gaming update notifications";
      wantedBy = [ "default.target" ];
      pathConfig.PathChanged = statusFile;
    };

    systemd.user.services.eac-nix-notify = {
      description = "Show the EAC Gaming update status";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe notify;
      };
    };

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
        RuntimeDirectory = runtimeDir;
        RuntimeDirectoryPreserve = "yes";
        ExecStart = lib.getExe update;
      };
    };
  };
}

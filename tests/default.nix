{ pkgs, nixpkgs, vendor }:
let
  sources = builtins.fromJSON (builtins.readFile ../packages/sources.json);
  evaluate = includeModule: extra: (nixpkgs.lib.nixosSystem {
    system = pkgs.stdenv.hostPlatform.system;
    modules = pkgs.lib.optionals includeModule [ ../modules ../modules/update.nix ] ++ [
      {
        system.stateVersion = "26.11";
        nixpkgs.config.allowUnfree = true;
        fileSystems."/" = { device = "/dev/vda"; fsType = "ext4"; };
        boot.loader.grub.enable = false;
      }
      extra
    ];
  }).config;
  baseline = evaluate false { };
  disabled = evaluate true { };
  amd = evaluate true { programs.eac-nix.enable = true; };
  nvidia = evaluate true {
    programs.eac-nix = { enable = true; nvidia.enable = true; };
    # Evaluate the opt-in configuration without building proprietary userspace.
    nixpkgs.config.nvidia.acceptLicense = true;
    hardware.graphics = { enable = true; enable32Bit = true; };
  };
  updater = evaluate true {
    programs.eac-nix.update = {
      enable = true;
      flake = builtins.path { path = ../.; name = "eac-nix-test-flake"; };
    };
  };
  fixture = name: kernel: pkgs.runCommand name { } ''
    mkdir -p "$out"
    touch "$out/init" "$out/initrd"
    chmod +x "$out/init"
    ln -s ${kernel} "$out/kernel"
    printf '%s' 'lockdown=integrity module.sig_enforce=1 iommu.passthrough=0 intel_iommu=on sysctl.kernel.kexec_load_disabled=1 lsm=landlock,lockdown,yama,integrity,bpf' > "$out/kernel-params"
  '';
  first = fixture "eac-fixture-first" "${vendor.kernel}/bzImage";
  second = fixture "eac-fixture-second" "${vendor.kernel}/bzImage";
  invalid = fixture "eac-fixture-invalid" "${pkgs.writeText "unsigned" "unsigned"}";
in
{
  module =
    assert disabled.system.build.toplevel.drvPath == baseline.system.build.toplevel.drvPath;
    assert !(disabled.system.build ? eacEspTool);
    assert !(disabled.systemd.sockets ? easyanticheat_eos);
    assert !(disabled.systemd.services ? eac-nix-update);
    assert !(disabled.systemd.user.paths ? eac-nix-notify);
    assert updater.systemd.services.eac-nix-update.serviceConfig.Type == "exec";
    assert updater.systemd.user.paths.eac-nix-notify.pathConfig.PathChanged == "/run/eac-nix-update/status";
    assert !(updater.systemd.sockets ? easyanticheat_eos);
    assert !(updater.system.build ? eacEspTool);
    assert amd.boot.kernelPackages.kernel.modDirVersion == sources.release;
    assert amd.systemd.sockets ? easyanticheat_eos;
    assert nvidia.hardware.nvidia.package.version == sources.driverVersion;
    assert nvidia.hardware.nvidia.package.open == vendor.nvidiaModules;
    assert builtins.deepSeq [
      disabled.system.build.toplevel.drvPath
      amd.system.build.toplevel.drvPath
      nvidia.system.build.toplevel.drvPath
    ] true;
    pkgs.runCommand "eac-nix-module-check" { } ''
      test -x ${updater.systemd.services.eac-nix-update.serviceConfig.ExecStart}
      test -x ${updater.systemd.user.services.eac-nix-notify.serviceConfig.ExecStart}
      touch "$out"
    '';
  esp-tool = amd.system.build.eacEspTool;
  esp-lifecycle = pkgs.runCommand "eac-nix-esp-lifecycle" {
    nativeBuildInputs = with pkgs; [ bash coreutils diffutils gnused util-linux sbsigntool ];
  } ''
    export EAC_NIX_CERT=${vendor.ca}/cachyos-eac-ca.crt
    export EAC_NIX_LOADER=${vendor.boot}/systemd-bootx64.efi
    mkdir -p esp/EFI/shared esp/loader/entries
    touch esp/EFI/shared/keep esp/loader/entries/nixos.conf
    # Redirect the privileged paths and mock only the mount and root checks.
    sed -e '/EUID == 0/d' -e '/^\[\[ $(findmnt/,/mounted vfat filesystem/d' \
      -e '/\[\[ -d \/sys\/firmware\/efi/d' \
      -e 's|/run/eac-nix-esp.lock|./esp.lock|' \
      -e 's|/nix/var/nix/gcroots/eac-nix|./roots|' \
      ${../scripts/esp.sh} > esp-tool
    bash -euo pipefail esp-tool install esp ${first}
    cp esp/loader/entries/eac-nix-gaming.conf original
    if bash -euo pipefail esp-tool install esp ${invalid}; then
      exit 1
    fi
    cmp original esp/loader/entries/eac-nix-gaming.conf
    bash -euo pipefail esp-tool install esp ${second}
    grep -F ${first}/init esp/loader/entries/eac-nix-previous.conf
    grep -F ${second}/init esp/loader/entries/eac-nix-gaming.conf
    cmp ${second}/kernel "esp/EFI/eac-nix/$(basename ${second})/linux.efi"
    cmp "$EAC_NIX_LOADER" esp/EFI/eac-nix/systemd-bootx64.efi
    touch -t 200001010000 esp/loader/entries/eac-nix-gaming.conf esp/EFI/eac-nix/systemd-bootx64.efi
    bash -euo pipefail esp-tool install esp ${second}
    test "$(stat -c %Y esp/loader/entries/eac-nix-gaming.conf)" = 946684800
    test "$(stat -c %Y esp/EFI/eac-nix/systemd-bootx64.efi)" = 946684800
    grep -F ${first}/init esp/loader/entries/eac-nix-previous.conf
    bash -euo pipefail esp-tool status esp
    bash -euo pipefail esp-tool remove esp
    bash -euo pipefail esp-tool remove esp
    test ! -e esp/EFI/eac-nix
    test ! -e esp/loader/entries/eac-nix-gaming.conf
    test ! -e esp/loader/entries/eac-nix-previous.conf
    test ! -e roots
    test -f esp/EFI/shared/keep
    test -f esp/loader/entries/nixos.conf
    touch "$out"
  '';
  signed-kernel = vendor.kernel;
  boot-next = pkgs.runCommand "eac-nix-boot-next-check" { nativeBuildInputs = [ pkgs.bash pkgs.util-linux ]; } ''
    mkdir -p esp/loader/entries esp/EFI/eac-nix
    printf 'EAC Gaming\n' > esp/loader/entries/eac-nix-gaming.conf
    printf 'EFI\n' > esp/EFI/eac-nix/systemd-bootx64.efi
    cat > firmware <<'FIRMWARE'
    BootOrder: 0004,0005
    Boot0004* Linux Boot Manager HD(1,GPT,aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa,0x800,0x800000)/\EFI\systemd\systemd-bootx64.efi
    Boot0000* NixOS EAC Gaming HD(1,GPT,aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa,0x800,0x800000)/File(\EFI\eac-nix\systemd-bootx64.efi)
    Boot0002* Other EAC HD(1,GPT,bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb,0x800,0x800000)/\EFI\eac-nix\systemd-bootx64.efi
    FIRMWARE
    cat > boot-next <<'SCRIPT'
    esp=esp
    findmnt() { echo /dev/example; }
    lsblk() {
      case "$2" in
        PARTUUID) echo aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa ;;
        PKNAME) echo null ;;
        PARTN) echo 1 ;;
      esac
    }
    efibootmgr() {
      if [[ $1 == -v ]]; then
        cat firmware
      else
        printf '%s\n' "$*" >> calls
      fi
    }
    SCRIPT
    sed -e '/EUID == 0/d' -e 's|/run/eac-nix-esp.lock|./esp.lock|' -e 's/-b \$disk/-e $disk/' \
      ${../scripts/boot-next.sh} >> boot-next
    bash -euo pipefail boot-next
    test "$(cat calls)" = '--bootnext 0000'
    printf 'BootNext: 0004\n' >> firmware
    if bash -euo pipefail boot-next; then
      exit 1
    fi
    test "$(cat calls)" = '--bootnext 0000'
    bash -euo pipefail boot-next --register
    test "$(cat calls)" = '--bootnext 0000'
    sed -i '/^Boot0000\*/d' firmware
    bash -euo pipefail boot-next --register
    test "$(tail -n1 calls)" = '--create-only --disk /dev/null --part 1 --label NixOS EAC Gaming --loader \EFI\eac-nix\systemd-bootx64.efi'
    touch "$out"
  '';
  notifications = pkgs.runCommand "eac-nix-notifications-check" { nativeBuildInputs = [ pkgs.bash ]; } ''
    cat > notify <<'SCRIPT'
    status_file=status
    timeout() {
      shift
      "$@"
    }
    notify-send() {
      printf '%s\n' "$@" >> calls
      return 1
    }
    SCRIPT
    cat ${../scripts/update-notify.sh} >> notify
    bash -euo pipefail notify
    test ! -e calls
    for state in building ready failed firmware-failed; do
      printf '%s\n' "$state" > status
      bash -euo pipefail notify
    done
    test "$(grep -Fxc -- '--icon=applications-games' calls)" = 2
    for icon in dialog-error dialog-warning; do
      grep -Fx -- "--icon=$icon" calls
    done
    touch "$out"
  '';
  signed-boot = vendor.boot;
  signed-nvidia = vendor.nvidiaModules;
  nvidia-module-tree = nvidia.system.modulesTree;
}

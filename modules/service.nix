{ lib, pkgs }:
let
  name = "easyanticheat_eos";
  binary = "/usr/local/bin/${name}";
  libraries = [ pkgs.systemd pkgs.stdenv.cc.cc.lib ];
in
{
  security.polkit.enable = true;
  security.polkit.enablePkexecWrapper = true;
  programs.nix-ld = {
    enable = true;
    inherit libraries;
  };

  systemd.tmpfiles.rules = [
    "d /usr/local/bin 0755 root root -"
    "d /usr/lib/systemd/system/sockets.target.d 0755 root root -"
  ];

  systemd.sockets.${name} = {
    wantedBy = [ "sockets.target" ];
    unitConfig.ConditionPathExists = binary;
    socketConfig.ListenSequentialPacket = "@${name}";
  };

  systemd.services.${name} = {
    requires = [ "${name}.socket" ];
    unitConfig.ConditionPathExists = binary;
    environment = {
      EAC_MODE_SERVICE = "1";
      NIX_LD = pkgs.stdenv.cc.bintools.dynamicLinker;
      NIX_LD_LIBRARY_PATH = lib.makeLibraryPath libraries;
    };
    serviceConfig = {
      ExecStart = binary;
      Type = "notify";
      NonBlocking = true;
      TimeoutStartSec = 10;
    };
  };
}

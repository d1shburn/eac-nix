{ pkgs, lib }:
let
  sources = import ./sources.nix;
  inherit (sources) release driverVersion;
  fetch = name: suffix: hash: pkgs.fetchurl {
    name = name + suffix;
    urls = [
      "https://archive.cachyos.org/archive/cachyos/${name}${suffix}"
      "https://cdn.cachyos.org/repo/x86_64/cachyos/${name}${suffix}"
    ];
    sha256 = hash;
  };
  unpack = { name, hash, signatureHash }:
    pkgs.runCommand "${name}-verified" {
      nativeBuildInputs = with pkgs; [ gnupg libarchive ];
      archive = fetch name ".pkg.tar.zst" hash;
      signature = fetch name ".pkg.tar.zst.sig" signatureHash;
    } ''
      gpgv --keyring ${./cachyos-release.gpg} "$signature" "$archive"
      mkdir "$out"
      bsdtar -xf "$archive" -C "$out" usr
    '';

  archives = lib.mapAttrs (_: unpack) sources.archives;
  ca = pkgs.runCommand "cachyos-eac-ca" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir "$out"
    cp ${archives.ca}/usr/share/cachyos-eac/cachyos-eac-ca.{crt,der} "$out/"
    for spec in crt:PEM der:DER; do
      fp=$(openssl x509 -in "$out/cachyos-eac-ca.''${spec%:*}" -inform "''${spec#*:}" -noout -fingerprint -sha256)
      test "''${fp#*=}" = "${sources.caFingerprint}"
    done
  '';
  verifyPe = file: ''
    test "$(sbverify --list ${file} | grep -c '^signature [0-9]')" = 1
    sbverify --cert ${ca}/cachyos-eac-ca.crt ${file}
  '';
  moduleDir = "usr/lib/modules/${release}";
  kernelImage = "${archives.kernel}/${moduleDir}/vmlinuz";
  loaderImage = "${archives.boot}/usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed";
  entries = lib.filter (line: line != "") (lib.splitString "\n" (builtins.readFile ./kernel-features.txt));
  features = builtins.listToAttrs (map (line:
    let fields = lib.splitString "=" line;
    in lib.nameValuePair (builtins.elemAt fields 0) (builtins.elemAt fields 1)
  ) entries);
  value = option: features.${option} or "n";
  kernelConfig = rec {
    isSet = option: builtins.hasAttr option features;
    getValue = option: features.${option} or null;
    isYes = option: value option == "y";
    isModule = option: value option == "m";
    isNo = option: value option == "n";
    isEnabled = option: isYes option || isModule option;
    isDisabled = isNo;
  };
  kernel = lib.makeOverridable ({ kernelPatches ? [ ], randstructSeed ? "", features ? { } }:
    assert lib.assertMsg (kernelPatches == [ ] && randstructSeed == "")
      "eac-nix uses an immutable vendor kernel and does not support kernel patches or a randstruct seed.";
    pkgs.runCommand "linux-cachyos-eac-${release}" {
      nativeBuildInputs = [ pkgs.sbsigntool pkgs.kmod ];
      passthru = {
        features = features // { ia32Emulation = kernelConfig.isYes "IA32_EMULATION"; };
        version = "7.3.7";
        modDirVersion = release;
        buildDTBs = false;
        target = "bzImage";
        configfile = pkgs.writeText "cachyos-eac-kernel-config" (lib.concatMapStrings (line: "CONFIG_${line}\n") entries);
        config = kernelConfig;
        kernelOlder = lib.versionOlder "7.3.7";
        kernelAtLeast = lib.versionAtLeast "7.3.7";
      };
    } ''
      ${verifyPe kernelImage}
      install -Dm644 ${kernelImage} "$out/bzImage"
      mkdir -p "$out/lib/modules"
      cp -r ${archives.kernel}/${moduleDir} "$out/lib/modules/${release}"
      chmod u+w "$out/lib/modules/${release}"
      rm "$out/lib/modules/${release}/vmlinuz"
      depmod -b "$out" ${release}
    ''
  ) { };
  nvidiaModules = pkgs.runCommand "cachyos-eac-nvidia-open-${driverVersion}" {
    nativeBuildInputs = [ pkgs.kmod ];
  } ''
    mkdir -p "$out/lib/modules/${release}"
    cp -r ${archives.nvidia}/${moduleDir}/extramodules "$out/lib/modules/${release}/"
    for module in "$out/lib/modules/${release}/extramodules/"*.ko.zst; do
      test "$(modinfo -F version "$module")" = "${driverVersion}"
      vermagic=$(modinfo -F vermagic "$module")
      test "''${vermagic%% *}" = "${release}"
      test "$(modinfo -F sig_key "$module")" = "${sources.moduleKey}"
    done
  '';
  boot = pkgs.runCommand "cachyos-eac-systemd-boot" {
    nativeBuildInputs = [ pkgs.sbsigntool ];
  } ''
    ${verifyPe loaderImage}
    install -Dm644 ${loaderImage} "$out/systemd-bootx64.efi"
  '';
in
{
  inherit ca kernel nvidiaModules boot;
  nvidiaDriver =
    ((pkgs.linuxPackages.nvidiaPackages.mkDriver {
      version = driverVersion;
      sha256_64bit = sources.driverHash;
      useSettings = false;
      usePersistenced = false;
    }).override { firmware = true; }).overrideAttrs (previous: {
      passthru = previous.passthru // {
        open = nvidiaModules;
      };
    });
}

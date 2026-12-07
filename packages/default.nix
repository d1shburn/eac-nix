{ pkgs, lib }:
let
  sources = builtins.fromJSON (builtins.readFile ./sources.json);
  inherit (sources) release driverVersion;
  version = lib.head (lib.splitString "-" release);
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
    let fields = builtins.match "([^=]+)=(.*)" line;
    in lib.nameValuePair (builtins.elemAt fields 0) (builtins.elemAt fields 1)
  ) entries);
  kernelConfig = rec {
    isSet = option: builtins.hasAttr option features;
    getValue = option: features.${option} or null;
    isYes = option: getValue option == "y";
    isModule = option: getValue option == "m";
    isNo = option: getValue option == "n";
    isEnabled = option: isYes option || isModule option;
    isDisabled = option: !isSet option || isNo option;
  };
  kernel = lib.makeOverridable ({ kernelPatches ? [ ], randstructSeed ? "", features ? { } }:
    assert lib.assertMsg (kernelPatches == [ ] && randstructSeed == "")
      "eac-nix uses an immutable vendor kernel and does not support kernel patches or a randstruct seed.";
    pkgs.runCommand "linux-cachyos-eac-${release}" {
      nativeBuildInputs = with pkgs; [ sbsigntool kmod python3 zstd ];
      passthru = {
        features = features // { ia32Emulation = kernelConfig.isYes "IA32_EMULATION"; };
        inherit version;
        modDirVersion = release;
        buildDTBs = false;
        target = "bzImage";
        configfile = pkgs.writeText "cachyos-eac-kernel-config" (lib.concatMapStrings (line: "CONFIG_${line}\n") entries);
        config = kernelConfig;
        kernelOlder = lib.versionOlder version;
        kernelAtLeast = lib.versionAtLeast version;
      };
    } ''
      ${verifyPe kernelImage}
      python3 ${../scripts/kernel_image.py} config ${kernelImage} > features
      cmp features ${./kernel-features.txt}
      install -Dm644 ${kernelImage} "$out/bzImage"
      mkdir -p "$out/lib/modules"
      cp -r ${archives.kernel}/${moduleDir} "$out/lib/modules/${release}"
      chmod u+w "$out/lib/modules/${release}"
      rm "$out/lib/modules/${release}/vmlinuz"
      depmod -b "$out" ${release}
    ''
  ) { };
  nvidiaModules = pkgs.runCommand "cachyos-eac-nvidia-open-${driverVersion}" {
    nativeBuildInputs = with pkgs; [ kmod openssl python3 zstd ];
  } ''
    python3 ${../scripts/kernel_image.py} certificate ${kernel}/bzImage > module-cert.der
    openssl x509 -inform DER -in module-cert.der -out module-cert.pem
    mkdir -p "$out/lib/modules/${release}"
    cp -r ${archives.nvidia}/${moduleDir}/extramodules "$out/lib/modules/${release}/"
    modules="$out/lib/modules/${release}/extramodules"
    for name in nvidia nvidia-drm nvidia-modeset nvidia-uvm nvidia-peermem; do
      test -f "$modules/$name.ko.zst"
    done
    in_tree_module=$(find "${kernel}/lib/modules/${release}/kernel" -name '*.ko.zst' -print -quit)
    kernel_vermagic=$(modinfo -F vermagic "$in_tree_module")
    test "''${kernel_vermagic%% *}" = "${release}"
    for module in "$modules/"*.ko.zst; do
      test "$(modinfo -F version "$module")" = "${driverVersion}"
      test "$(modinfo -F vermagic "$module")" = "$kernel_vermagic"
      zstd -dc -- "$module" | python3 ${../scripts/module-signature.py} module.ko signature.der
      # Use the verified kernel's built-in signing certificate as the trust anchor.
      openssl cms -verify -binary -inform DER -in signature.der -content module.ko \
        -certfile module-cert.pem -nointern -noverify -out /dev/null
    done
  '';
  # These external modules are already trusted by the vendor kernel.
  # Assemble one tree without Nixpkgs' certificate aggregation for locally built modules.
  nvidiaModulesTree = pkgs.runCommand "cachyos-eac-modules-with-nvidia-${release}" {
    nativeBuildInputs = [ pkgs.kmod ];
  } ''
    mkdir -p "$out"
    cp -a ${kernel}/lib "$out/"
    chmod u+w "$out/lib/modules/${release}"
    cp -r ${nvidiaModules}/lib/modules/${release}/extramodules "$out/lib/modules/${release}/"
    depmod -b "$out" ${release}
  '';
  boot = pkgs.runCommand "cachyos-eac-systemd-boot" {
    nativeBuildInputs = [ pkgs.sbsigntool ];
  } ''
    ${verifyPe loaderImage}
    install -Dm644 ${loaderImage} "$out/systemd-bootx64.efi"
  '';
in
{
  inherit ca kernel nvidiaModules nvidiaModulesTree boot;
  espTool = pkgs.writeShellApplication {
    name = "eac-nix-esp";
    runtimeInputs = with pkgs; [ coreutils diffutils gnused util-linux sbsigntool ];
    text = ''
      export EAC_NIX_CERT=${ca}/cachyos-eac-ca.crt
      export EAC_NIX_LOADER=${boot}/systemd-bootx64.efi
      ${builtins.readFile ../scripts/esp.sh}
    '';
  };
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

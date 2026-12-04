# eac-nix

**Experimental.** An opt-in NixOS boot configuration for Easy Anti-Cheat Linux v2 using original CachyOS-signed binaries. Fortnite and other protected games require an end-to-end hardware and game test. This project is independent and unaffiliated with Epic Games, CachyOS, or NixOS.

## Requirements

Use x86_64 UEFI, firmware Secure Boot in User Mode, TPM 2.0 with a measured boot event log, and IOMMU enabled in firmware (AMD IOMMU or Intel VT-d). The module targets NixOS 26.11 and inherits the selected CachyOS kernel build’s CPU requirements. Build a normal NixOS configuration with its own supported Secure Boot path first. A normal Lanzaboote installation can coexist with the separately deployed CachyOS-signed boot manager.

The kernel and modules come from the standard CachyOS x86_64 repository. The Zen 4 repository publishes separate builds under the same filenames. The CachyOS kernel and boot manager are pinned with SHA-256 and checked with the pinned CachyOS release key and EAC CA. The NVIDIA variant uses CachyOS-signed open modules for Turing and newer, with version-matched NVIDIA 620.85.02 userspace, 32-bit libraries and GSP firmware. Firmware enforces the PE chain and the vendor kernel enforces the kernel module signatures. Build checks compare NVIDIA vermagic, driver version and signing key ID. The kernel's embedded config is recorded as `packages/kernel-features.txt` for evaluation without import-from-derivation.

## Configure

Add the input to your flake.

```nix
inputs.eac-nix = {
  url = "github:d1shburn/eac-nix";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Create a **second** `nixosConfigurations` output using the same filesystem and user modules as your normal output. Add `inputs.eac-nix.nixosModules.default` only to the second output. If you also import a separate boot manager such as Lanzaboote in the gaming output, disable it there. The EAC system needs a regular external NixOS initrd without embedded secrets. This configuration is built for explicit deployment from the normal system.

For AMD or Intel graphics, add the following module to that output.

```nix
{ programs.eac-nix.enable = true; }
```

For NVIDIA open kernel modules, enable the matching NVIDIA bundle and 32-bit graphics.

```nix
{
  programs.eac-nix = {
    enable = true;
    nvidia.enable = true;
  };
  hardware.graphics.enable = true;
  hardware.graphics.enable32Bit = true;
  nixpkgs.config.allowUnfree = true;
  # Set this only after accepting the NVIDIA Software License.
  nixpkgs.config.nvidia.acceptLicense = true;
}
```

[NVIDIA Software License](https://www.nvidia.com/content/DriverDownloads/licence.php?lang=us)

The feature defaults to disabled. Remove any DKMS or other independently built external kernel modules from the gaming configuration. The vendor kernel will reject modules without a trusted signature. Proprietary NVIDIA kernel modules, ZFS and third-party NIC modules require separate signed vendor packages and are outside the current feature set.

## Secure Boot and deployment

Back up existing PK, KEK and db data and their private signing keys before changing anything. Verify that the normal NixOS generation boots with Secure Boot enabled. With root permissions, check `sbctl status`, `sbctl list-enrolled-keys`, `bootctl status`, and `efibootmgr -v`. The normal boot must remain first in BootOrder.

For an existing sbctl enrollment, first check whether the expected CachyOS EAC CA is already in firmware db. If it is absent, obtain the verified certificate from the project's locked checkout with `nix build .#ca -o result-ca` and compare the SHA-256 fingerprint with `packages/sources.nix` and the certificate published by CachyOS. With the original enrolled KEK and the installed sbctl version's `--help` checked, use the commands below for the default sbctl directory. Inspect other custom certificates first. The operation appends the local custom db set. [CachyOS Secure Boot instructions](https://wiki.cachyos.org/configuration/easy_anti_cheat/#if-you-already-use-secure-boot)

```sh
openssl x509 -in result-ca/cachyos-eac-ca.crt -noout -fingerprint -sha256
sudo install -Dm644 result-ca/cachyos-eac-ca.der /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der
```

**Explicit firmware change.** Run the next command only after verifying the fingerprint, confirming the CA is absent, and reviewing the enrollment set.

```sh
sudo sbctl enroll-keys --append --partial db --custom --ignore-immutable
sudo sbctl list-enrolled-keys
```

If the matching private KEK is unavailable, obtain a firmware-specific recovery plan first. Enrollment and signing of the normal boot are independent administrator operations. Keep the two CachyOS EFI binaries byte-for-byte unchanged.

Build both outputs from your host flake, replacing `gaming` with its EAC configuration name. Run on the normal boot and substitute your ESP mountpoint if needed.

```sh
nix build --no-update-lock-file .#nixosConfigurations.gaming.config.system.build.toplevel -o result-eac --max-jobs 1 --cores 2
nix build --no-update-lock-file .#nixosConfigurations.gaming.config.system.build.eacEspTool -o result-eac-tool --max-jobs 1 --cores 2
sudo ./result-eac-tool/bin/eac-nix-esp install /boot ./result-eac
```

The tool checks the ESP mount, verifies the original EFI signatures, installs the generation's kernel and initrd under `EFI/eac-nix`, registers a GC root and publishes `loader/entries/eac-nix-gaming.conf`. It performs no UEFI variable writes. The normal systemd-boot menu may also list the EAC entry because the ESP is shared. Use the firmware path below when testing EAC. Both systems share their filesystems and user data.

Inspect `findmnt /boot`, `lsblk -o NAME,PATH,PARTN,PARTUUID,FSTYPE,MOUNTPOINTS` and `sudo efibootmgr -v`. Create a UEFI entry manually **once**, using the disk and partition number that actually host the mounted ESP. Example for partition 1 of a specific NVMe disk.

```sh
sudo efibootmgr --create-only --disk /dev/nvme0n1 --part 1 \
  --label "NixOS EAC Gaming" --loader '\EFI\eac-nix\systemd-bootx64.efi'
sudo efibootmgr -v
```

Set `sudo efibootmgr --bootnext XXXX` to the exact four-digit entry you just verified, then reboot. Hold Space to show the signed systemd-boot menu and select **EAC Gaming**. A later reboot uses the normal BootOrder again. These commands must be invoked explicitly by the administrator.

## Launcher and diagnosis

The optional official Linux launcher is available as `pkgs.epic-games-launcher` in 26.11. Its version follows the consumer’s nixpkgs lock. Install it in the gaming configuration if desired. Set up the publisher's service using Epic's supplied installer. If the desktop runtime cannot prompt for authentication, use the official standalone setup procedure outside its sandbox. The NixOS socket activates the installed service at `/usr/local/bin/easyanticheat_eos`. After the first successful installer run, reboot into EAC again or start `easyanticheat_eos.socket` from the EAC system. [Epic launcher](https://launcher.epicgames.com/) · [Epic Linux setup](https://www.easy.ac/support/articles#linux-setup)

```sh
uname -r
cat /proc/cmdline
bootctl status
sudo efibootmgr -v
sudo sbctl status
sudo sbctl list-enrolled-keys
sudo tpm2_eventlog /sys/kernel/security/tpm0/binary_bios_measurements
cat /sys/kernel/security/lockdown /sys/kernel/security/lsm
cat /sys/module/module/parameters/sig_enforce /proc/sys/kernel/kexec_load_disabled
find /sys/kernel/iommu_groups -mindepth 1 -maxdepth 1
systemctl status easyanticheat_eos.socket
journalctl -b -u easyanticheat_eos.service
nvidia-smi
```

The NVIDIA command applies to NVIDIA systems. Confirm the firmware BootCurrent matches the EAC entry and inspect the TPM log for both image measurements and the validating authority. An enabled Secure Boot flag and a successful build alone do not demonstrate acceptance by Epic. The separate initrd follows the vendor boot-manager path and needs verification on real hardware. NixOS audio, networking, graphics and service startup also require runtime checks.

## Update

Run `nix flake check --max-jobs 1 --cores 2` and rebuild both EAC outputs. Deploy explicitly and keep the normal system as the default. Old staged EAC generations and GC roots stay available during update. To reclaim them after a confirmed update, boot the normal system, check the references in the active BLS file, and remove only the exact old generation's directory under `EFI/eac-nix` and corresponding symlink under `/nix/var/nix/gcroots/eac-nix`. For a pin update, obtain each archive and its signature from CachyOS, verify against the trusted release key, record hashes, extract config facts from the signed kernel, and review the CA and NVIDIA versions as a set.

## Uninstall or migrate

Boot the normal path and verify it independently with Secure Boot. Preserve the deployment tool until ESP cleanup finishes. Inspect `sudo efibootmgr -v` and match both the partition and `\EFI\eac-nix\systemd-bootx64.efi`. If BootNext points to that record, clear it with `sudo efibootmgr -N`. Remove only the matching record with `sudo efibootmgr -b XXXX -B`. If the record is already absent, skip that operation.

Run `sudo ./result-eac-tool/bin/eac-nix-esp remove /boot` from the normal path. It removes the project BLS file, EFI directory and GC roots, and may be run again. Remove the gaming output and flake input, refresh the lock, rebuild the normal system, and remove EAC result links and any temporary profiles. Let Nix collect unreachable paths. When migrating, install the replacement and verify it through its documented boot path.

The Epic installer owns the binary, vendor units and any downloaded state outside the Nix Store. Use the publisher's uninstaller once you no longer need it, and verify that `/usr/local/bin/easyanticheat_eos` and vendor unit files are gone. Run the uninstaller before removing the gaming configuration if it requires that environment. Keep game data independently if desired. Firmware certificates and private keys remain administrator-managed. Keep shared or still-used db entries and keys. Removing the CachyOS CA, if desired, requires a separately reviewed firmware operation and explicit confirmation.

## Credits

CachyOS provides the signed artifacts, public package key and documented command-line requirements. Chaotic-Nyx demonstrated NixOS integration with signed CachyOS systemd-boot and documented the Epic service socket protocol, with credits to neoney. The `samos667/eacnix` project documents a Fedora/Bazzite alternative. No runtime dependency on either project is needed. The checked-in public verification key is from the CachyOS keyring. The MIT license covers this project's original code. Vendor binaries retain their upstream licensing.

- [CachyOS EAC guide and scripts](https://wiki.cachyos.org/configuration/easy_anti_cheat/) · [CachyOS-Settings (GPL-3.0)](https://github.com/CachyOS/CachyOS-Settings) · [CachyOS kernel packaging](https://github.com/CachyOS/linux-cachyos)
- [Chaotic-Nyx (MIT)](https://github.com/chaotic-cx/nyx) · [samos667/eacnix](https://github.com/samos667/eacnix)
- [Epic Linux v2 beta announcement](https://onlineservices.epicgames.com/news/eac-linux-v2-brings-fortnite-to-linux-in-beta)

# Deployment

Verify ordinary Secure Boot first. Back up the ESP and the firmware trust database. Keep signing keys on an encrypted external backup. The EAC profile uses an external initrd, so leave `boot.initrd.secrets` empty and omit independently built external kernel modules.

Disable any separately imported boot manager such as Lanzaboote in the EAC output. Keep your ordinary boot manager enabled in the ordinary output.

On NVIDIA hosts, add this to the EAC output after accepting the NVIDIA license.

```nix
{
  programs.eac-nix.nvidia.enable = true;
  hardware.graphics.enable32Bit = true;
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.nvidia.acceptLicense = true;
}
```

## Trust and initial boot entry

Check `sudo sbctl status`, `sudo sbctl list-enrolled-keys` and `sudo efibootmgr -v`. If CachyOS EAC CA is already enrolled, compare it with the certificate from the locked input.

```sh
nix build --no-update-lock-file --inputs-from . 'eac-nix#ca' -o result-eac-ca
openssl x509 -in result-eac-ca/cachyos-eac-ca.crt -noout -fingerprint -sha256
```

If it is absent, use the [CachyOS enrollment procedure](https://wiki.cachyos.org/configuration/easy_anti_cheat/#if-you-already-use-secure-boot). Review the certificates and signing authority before changing firmware trust.

For automatic deployment and UEFI registration, configure the updater below and run `sudo nixos-rebuild switch` once the CA is enrolled.

For manual deployment, build from the host checkout and install to the mounted ESP. Substitute the host's configuration name and ESP path as needed.

```sh
nix build --no-update-lock-file '.#nixosConfigurations.nixos-eac.config.system.build.toplevel' -o result-eac --max-jobs 1 --cores 2
sudo ./result-eac/eac-nix-esp install /boot ./result-eac
```

The updater registers **NixOS EAC Gaming** in UEFI after successful deployment. For manual-only deployment, identify the ESP with `findmnt /boot` and `lsblk -o NAME,PATH,PARTN,PARTUUID,FSTYPE,MOUNTPOINTS`, then register it once using the matching disk and partition.

```sh
sudo efibootmgr --create-only --disk /dev/nvme0n1 --part 1 \
  --label "NixOS EAC Gaming" --loader '\EFI\eac-nix\systemd-bootx64.efi'
sudo efibootmgr -v
```

At startup, open your firmware's one-time boot menu and choose **NixOS EAC Gaming**. Hold **Space** while the CachyOS loader starts and select **EAC Gaming**. Ordinary startup still follows the firmware's existing BootOrder.

## Automatic updates

Import this module in the **ordinary** output. Both outputs should use the same host modules and locked inputs.

```nix
{
  imports = [ inputs.eac-nix.nixosModules.update ];
  programs.eac-nix.update = {
    enable = true;
    flake = self.outPath;
    configuration = "nixos-eac";
  };
}
```

After this one-time setup, run `sudo nixos-rebuild switch` as usual. The updater runs asynchronously on ordinary boot and when a switch changes the host flake snapshot. Desktop sessions with a Freedesktop notification service show the start and result. A `nixos-rebuild boot` update runs the updater when that generation boots.

> [!TIP]
> Update the `eac-nix` input in the host lock file to opt in to newly merged CachyOS packages. Then run the normal switch. Read the deployment result with `journalctl -u eac-nix-update`, or retry with `sudo systemctl restart eac-nix-update`.

If the firmware menu hides entries outside BootOrder, run `sudo eac-nix-boot-next` for one EAC boot. It preserves any existing BootNext selection. Set `programs.eac-nix.update.registerBootEntry = false` to manage the firmware entry manually.

Publication checks the signed kernel and boot manager, stages generation files, then atomically replaces the active loader entry. An identical deployment leaves ESP files alone. A build or validation failure preserves the active entry. After successful publication, the previous generation remains in the CachyOS menu if its files and kernel signature are valid. Use a retained signed closure to reinstall an older generation. The tool retains deployed closures with GC roots until removal.

## Runtime verification

Install Epic's official service as described in the [Easy Anti-Cheat Linux setup](https://www.easy.ac/support/articles#linux-setup) and reboot to the EAC entry. Verify the actual firmware BootCurrent and the measured boot chain.

```sh
uname -r
bootctl status
sudo efibootmgr -v
sudo sbctl status
sudo tpm2_eventlog /sys/kernel/security/tpm0/binary_bios_measurements
cat /sys/kernel/security/lockdown /sys/module/module/parameters/sig_enforce
systemctl status easyanticheat_eos.socket
journalctl -b -u easyanticheat_eos.service
nvidia-smi
```

The NVIDIA command applies to NVIDIA systems. Confirm the validating authority in the TPM event log and test the actual game. The build verifies CachyOS package and PE signatures. It also verifies the NVIDIA module signatures against the signing certificate embedded in the signed kernel and compares module ABI markers and driver versions. The firmware and vendor kernel enforce those signatures at runtime.

## Remove

1. Boot ordinary NixOS. Disable or remove the updater and switch. If removing it from the configuration, keep the deployment tool until ESP cleanup is complete. Confirm that `eac-nix-update.service` is inactive.
2. Use `sudo efibootmgr -v` to identify the exact EAC entry by ESP partition and `\EFI\eac-nix\systemd-bootx64.efi`. If BootNext points to that entry, clear it with `sudo efibootmgr -N`. Remove only the EAC entry with `sudo efibootmgr -b XXXX -B`. Omit this step if the entry is absent.
3. Run `sudo ./result-eac/eac-nix-esp remove /boot`, then `sudo ./result-eac/eac-nix-esp status /boot`. The latter prints nothing when the project's ESP paths and GC roots are gone. The tool is also available as the `espTool` package if the EAC output was already removed.
4. Uninstall the official Epic service with its vendor uninstaller if you no longer need it. Verify the absence of `/usr/local/bin/easyanticheat_eos` and any vendor-installed unit files or drop-ins. The NixOS service and socket are included only in the EAC profile. Keep the launcher, installed games and user data unless you intend to remove them separately.
5. Remove the EAC output, module imports and flake input, refresh the lock and rebuild ordinary NixOS. Unlink the explicit EAC build results and run the usual Nix GC when no retained profile references the former closures. Shared packages remain reachable through ordinary profiles.
6. Verify `sudo efibootmgr -v`, `sudo bootctl list`, `systemctl list-unit-files 'easyanticheat_eos.*' 'eac-nix-update.*'` and `nix-store --gc --print-roots`. Leave shared UEFI certificates in place. Removing any certificate is a separate firmware operation.

## Maintainer workflow

**Update CachyOS EAC** checks the official repository daily at 03:27 UTC or on manual dispatch from the default branch. Enable **Allow GitHub Actions to create and approve pull requests** in the repository's Actions settings for PR creation. The workflow token writes only in the publishing job and the workflow pushes only to a candidate branch. The separate PR checks may require approval in GitHub.

Reproduce the update locally with the locked tools.

```sh
nix develop .#update --no-update-lock-file --command python3 -B scripts/update-cachyos.py
nix flake check path:. --no-update-lock-file --max-jobs 1 --cores 2
```

The updater uses the checked-in CachyOS OpenPGP keyring to verify the repository index and package signatures. It updates archive and signature hashes and derives the Nix kernel configuration from the signed image. A driver change requires the matching signed CachyOS `nvidia-utils` package and its exact PKGBUILD checksum. Nixpkgs fetches the NVIDIA installer when building userspace on an opted-in host and verifies the installer against CachyOS's published SHA-256.

> [!NOTE]
> An upstream signing key or Secure Boot CA change requires maintainer review. CI checks the signed boot files, NVIDIA modules, NixOS evaluation and ESP publication with fixtures. Verify the boot chain and game on real hardware after a release.

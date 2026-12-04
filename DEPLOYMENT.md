# Deployment

Verify ordinary Secure Boot first. Back up the ESP and the firmware trust database. Keep signing keys on an encrypted external backup. The EAC profile uses an external initrd, so leave `boot.initrd.secrets` empty and omit independently built external kernel modules.

## Trust and initial boot entry

Check `sudo sbctl status`, `sudo sbctl list-enrolled-keys` and `sudo efibootmgr -v`. If CachyOS EAC CA is already enrolled, compare it with the certificate from the locked input.

```sh
nix build --no-update-lock-file --inputs-from . 'eac-nix#ca' -o result-eac-ca
openssl x509 -in result-eac-ca/cachyos-eac-ca.crt -noout -fingerprint -sha256
```

If it is absent, use the [CachyOS enrollment procedure](https://wiki.cachyos.org/configuration/easy_anti_cheat/#if-you-already-use-secure-boot). Review the certificates and signing authority before changing firmware trust.

From the host checkout, build and then deploy to the mounted ESP. Substitute the host's configuration name and ESP path as needed.

```sh
nix build --no-update-lock-file '.#nixosConfigurations.nixos-eac.config.system.build.toplevel' -o result-eac --max-jobs 1 --cores 2
nix build --no-update-lock-file '.#nixosConfigurations.nixos-eac.config.system.build.eacEspTool' -o result-eac-tool --max-jobs 1 --cores 2
sudo ./result-eac-tool/bin/eac-nix-esp install /boot ./result-eac
```

Match the mounted ESP with `findmnt /boot`, `lsblk -o NAME,PATH,PARTN,PARTUUID,FSTYPE,MOUNTPOINTS` and `sudo efibootmgr -v`. Create the entry once, after verifying the disk and partition.

```sh
sudo efibootmgr --create-only --disk /dev/nvme0n1 --part 1 \
  --label "NixOS EAC Gaming" --loader '\EFI\eac-nix\systemd-bootx64.efi'
sudo efibootmgr -v
```

Verify ordinary NixOS is still first in BootOrder. To boot EAC once, set BootNext to the verified entry number with `sudo efibootmgr --bootnext XXXX`, or use the helper below. Reboot, hold **Space** and select **EAC Gaming**. The next restart returns to the ordinary BootOrder.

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

The updater runs on ordinary boot and when an ordinary switch changes the flake snapshot. It uses one build job and two cores. The regular system build does not depend on the EAC closure. A failed EAC build leaves the last published entry intact. Read the result with `journalctl -u eac-nix-update`, or retry with `sudo systemctl restart eac-nix-update`. A `nixos-rebuild boot` update runs the updater when that generation boots.

Run `sudo eac-nix-boot-next` from the ordinary system to select the already registered EAC firmware entry for one boot. It matches the ESP partition and refuses to replace an existing BootNext selection.

Publication checks the signed kernel and boot manager, copies generation-specific files, then atomically replaces the active loader entry. When the old kernel verifies with the new CA, the previous entry remains available in the CachyOS menu. Use the same signed profile closure with the deployment tool to reinstall an older generation if needed. Keep old GC roots until the replacement has been tested.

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

The NVIDIA command applies to NVIDIA systems. Confirm the validating authority in the TPM event log and test the actual game. The build verifies package signatures and compares the vendor NVIDIA module release, driver version and signing certificate serial. The firmware and vendor kernel enforce those signatures at runtime.

## Remove

1. Boot ordinary NixOS. Disable or remove the updater and switch. If removing it from the configuration, keep the deployment tool until ESP cleanup is complete. Confirm that `eac-nix-update.service` is inactive.
2. Use `sudo efibootmgr -v` to identify the exact EAC entry by ESP partition and `\EFI\eac-nix\systemd-bootx64.efi`. If BootNext points to that entry, clear it with `sudo efibootmgr -N`. Remove only the EAC entry with `sudo efibootmgr -b XXXX -B`. Omit this step if the entry is absent.
3. Run `sudo ./result-eac-tool/bin/eac-nix-esp remove /boot`, then `sudo ./result-eac-tool/bin/eac-nix-esp status /boot`. The latter prints nothing when the project's ESP paths and GC roots are gone. The tool is also available as the `espTool` package if the EAC output was already removed.
4. Uninstall the official Epic service with its vendor uninstaller if you no longer need it. Verify the absence of `/usr/local/bin/easyanticheat_eos` and any vendor-installed unit files or drop-ins. The NixOS service and socket are included only in the EAC profile. Keep the launcher, installed games and user data unless you intend to remove them separately.
5. Remove the EAC output, module imports and flake input, refresh the lock and rebuild ordinary NixOS. Unlink the explicit EAC build results and run the usual Nix GC when no retained profile references the former closures. Shared packages remain reachable through ordinary profiles.
6. Verify `sudo efibootmgr -v`, `sudo bootctl list`, `systemctl list-unit-files 'easyanticheat_eos.*' 'eac-nix-update.*'` and `nix-store --gc --print-roots`. Leave shared UEFI certificates in place. Removing any certificate is a separate firmware operation.

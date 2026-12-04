# eac-nix

An experimental NixOS boot configuration for Easy Anti-Cheat Linux v2. It builds a separate profile with the original CachyOS-signed kernel and EFI boot manager. The ordinary NixOS boot remains independent.

## Requirements

- NixOS 26.11 on x86_64 UEFI, Secure Boot in User Mode, TPM 2.0 and enabled IOMMU.
- An ordinary boot path that already works with Secure Boot.
- The verified CachyOS EAC CA enrolled in the firmware `db`.
- For NVIDIA, a Turing-or-newer GPU and acceptance of the NVIDIA software license.

> [!NOTE]
> One user reported completing a Fortnite match on NixOS 26.11 with Secure Boot enabled and an RTX 5070. The first launch after installing Epic's service returned Unexpected error (#1), and the retry worked. AMD and Intel configurations use the vendor kernel's in-tree drivers. They have not been verified in a Fortnite match.

## Connect

Add the input to your host flake and use the same common modules for both configurations.

```nix
inputs.eac-nix = {
  url = "github:d1shburn/eac-nix";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Import `inputs.eac-nix.nixosModules.default` in the separate `nixos-eac` output. Disable any other boot manager such as Lanzaboote in that output.

```nix
{
  programs.eac-nix.enable = true;

  # NVIDIA hosts only, after reading and accepting the NVIDIA license.
  programs.eac-nix.nvidia.enable = true;
  hardware.graphics.enable32Bit = true;
  nixpkgs.config.allowUnfree = true;
  nixpkgs.config.nvidia.acceptLicense = true;
}
```

See [Deployment](DEPLOYMENT.md) for the initial firmware entry, optional automatic updates, boot selection and recovery. Install the Easy Anti-Cheat service using Epic's official installer.

## Update and remove

The optional updater rebuilds EAC from the activated ordinary flake snapshot and publishes it after a successful build. Use `sudo eac-nix-boot-next` for one-time boot selection. Choose the previous EAC entry if a newly deployed generation fails.

For a complete uninstall, disable the updater and follow [Removal](DEPLOYMENT.md#remove). This covers the firmware entry, ESP files, GC roots and Epic's separate installer state.

## License

MIT, Copyright (c) 2026 d1shburn. Vendor binaries retain their upstream licensing. CachyOS supplies the signed binaries, signing material and [EAC instructions](https://wiki.cachyos.org/configuration/easy_anti_cheat/). The Epic service integration follows [Chaotic Nyx](https://github.com/chaotic-cx/nyx/blob/main/modules/nixos/cachyos-eac.nix), with credits to neoney. This project is independent of Epic Games, CachyOS and NixOS.

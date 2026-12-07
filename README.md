Run games that require Easy Anti-Cheat Linux v2 from a separate NixOS configuration with the original CachyOS-signed kernel and EFI boot manager.

## Setup

Requires NixOS 26.11 on x86_64 UEFI, working Secure Boot in User Mode, TPM 2.0, IOMMU and the CachyOS EAC CA enrolled in the firmware `db`.

```nix
inputs.eac-nix = {
  url = "github:d1shburn/eac-nix";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Share your host modules with a second configuration named `nixos-eac`. Import `inputs.eac-nix.nixosModules.default` there and set `programs.eac-nix.enable = true`. For NVIDIA, enable `programs.eac-nix.nvidia.enable` on Turing or newer and accept the NVIDIA license. Follow [Deployment](DEPLOYMENT.md) for the initial firmware setup, updater configuration and removal.

> [!TIP]
> With the updater enabled, `sudo nixos-rebuild switch` updates EAC Gaming in the background and sends desktop notifications when it starts and finishes. At startup, choose **NixOS EAC Gaming** in the firmware boot menu, then **EAC Gaming** in the CachyOS loader. Update the `eac-nix` input in your host lock file to pick up newly merged CachyOS packages.

> [!NOTE]
> Install Epic's EAC service with its official installer. If the EAC update fails, check `journalctl -u eac-nix-update`. The last published entry stays available. If a successfully published generation fails to boot, select **EAC Gaming (previous)**.

## Maintenance

The daily **Update CachyOS EAC** workflow verifies upstream packages and runs the Nix checks before opening a PR. It also supports manual dispatch on the default branch. See [Maintainer workflow](DEPLOYMENT.md#maintainer-workflow).

## License

MIT, Copyright (c) 2026 d1shburn. Vendor binaries retain their upstream licenses. The Epic service integration follows [Chaotic Nyx](https://github.com/chaotic-cx/nyx/blob/main/modules/nixos/cachyos-eac.nix), with credit to neoney. This project is independent of Epic Games, CachyOS and NixOS.

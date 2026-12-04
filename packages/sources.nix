{
  release = "7.3.7-2-cachyos-eac";
  driverVersion = "620.85.02";
  # NVIDIA .run checksum from CachyOS-PKGBUILDS ece99f1.
  driverHash = "7e4d8a1e690ca3d4b9bd5650d19450b864ef970eb4d0a8b3a74dfcb84395e534";
  moduleKey = "76:A5:AE:EB:3E:13:23:C6:12:64:33:C1:4F:B3:F3:60:CB:1D:B0:BC";
  caFingerprint = "2D:EC:B6:43:0E:3A:D1:22:1A:4E:6F:D3:20:00:29:7F:13:BE:51:DC:76:AB:76:F4:1F:26:FE:44:C5:E8:36:AD";
  archives = {
    kernel = {
      name = "linux-cachyos-eac-7.3.7-2-x86_64";
      hash = "b7f2a9e305d1fbcc8ac4f4d2433d2cb9e849083458efb17b1f28564598671f37";
      signatureHash = "9d070afbfe596013579212fa510dbff24d62ae9c76904f9deabde65e2420cce4";
    };
    nvidia = {
      name = "linux-cachyos-eac-nvidia-open-7.3.7-2-x86_64";
      hash = "4d346783573f3d6085368c892be961f54594c2d80940f33aac700dc541ce14cc";
      signatureHash = "94e932a6136db6e523cece88c6255f1bff15201becfef20cabe1bb398c5e2a8b";
    };
    boot = {
      name = "systemd-boot-cachyos-signed-262.2_1-1-x86_64";
      hash = "5553a8bf9a99c9d92414414e9914fb035608aebf009c379af0d367257aadfca6";
      signatureHash = "3ff0a93582f6fc8addf31c83b0fdd780a9a361d9c56dab183af4ee9b33a503fa";
    };
    ca = {
      name = "cachyos-eac-signing-key-1-2-any";
      hash = "aa7af8efed0ac20818a0fc423221507242376abab3249bac41524ddf3b4bc48d";
      signatureHash = "b0c23592238ee7e324226ad61d250fa6fe6b89bf2010b41cc4866396b64272a9";
    };
  };
}

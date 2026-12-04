{
  release = "7.3.7-2-cachyos-eac";
  driverVersion = "620.85.02";
  # NVIDIA .run checksum from CachyOS-PKGBUILDS ece99f1.
  driverHash = "7e4d8a1e690ca3d4b9bd5650d19450b864ef970eb4d0a8b3a74dfcb84395e534";
  moduleKey = "3B:CD:74:16:1D:67:1A:49:72:4A:4D:ED:90:B4:5E:72:04:E4:FB:20";
  caFingerprint = "2D:EC:B6:43:0E:3A:D1:22:1A:4E:6F:D3:20:00:29:7F:13:BE:51:DC:76:AB:76:F4:1F:26:FE:44:C5:E8:36:AD";
  archives = {
    kernel = {
      name = "linux-cachyos-eac-7.3.7-2-x86_64";
      hash = "174b526188eca1b633d09c625685c72e94bb8a7404959092005246c8ad82513f";
      signatureHash = "1dc6f2630dd7bd73e4fbe72b40e53a8a87f84495dab914e0f2a02ea89ed26f0d";
    };
    nvidia = {
      name = "linux-cachyos-eac-nvidia-open-7.3.7-2-x86_64";
      hash = "2b958f0431faba016faedfb88892cbef396c6cc611804ffbb3799171733adc5b";
      signatureHash = "6ae9a6875ab7098883c37e597086841cb684c71d8d8aa7b2f15d0e2691c17a33";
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

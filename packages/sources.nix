{
  release = "7.3.7-3-cachyos-eac";
  driverVersion = "620.85.02";
  # NVIDIA .run checksum from download.nvidia.com (620.85.02).
  driverHash = "7e4d8a1e690ca3d4b9bd5650d19450b864ef970eb4d0a8b3a74dfcb84395e534";
  moduleKey = "23:72:FA:7B:69:A0:5A:DE:FE:D0:23:84:B1:A1:30:A5:B2:83:A6:AF";
  caFingerprint = "2D:EC:B6:43:0E:3A:D1:22:1A:4E:6F:D3:20:00:29:7F:13:BE:51:DC:76:AB:76:F4:1F:26:FE:44:C5:E8:36:AD";
  archives = {
    kernel = {
      name = "linux-cachyos-eac-7.3.7-3-x86_64";
      hash = "1f016955f3064d6d2e8bc29260feb6a6cee15c05cea8656a935b7590d34d4cc3";
      signatureHash = "60fb77de8912e1a8de7565097379bbfaba851abba1668f651bc6cc9d08f79b2f";
    };
    nvidia = {
      name = "linux-cachyos-eac-nvidia-open-7.3.7-3-x86_64";
      hash = "dff979a7d0160b7b659ce5b6c50de987b717b0067e6463ce4f193fda172a8df0";
      signatureHash = "5c50183280a355b40939cab491aa766724061314f59420d3fedfdb47424aeb74";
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

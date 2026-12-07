"""Split a signed, decompressed Linux module into its payload and detached CMS signature."""

import struct
import sys
from pathlib import Path


magic = b"~Module signature appended~\n"
trailer = struct.Struct(">BBBBB3sI")
module = sys.stdin.buffer.read()

if not module.endswith(magic) or len(module) < len(magic) + trailer.size:
    raise SystemExit("Missing Linux module signature trailer")

offset = len(module) - len(magic) - trailer.size
_, _, identifier, signer_len, key_id_len, padding, size = trailer.unpack_from(module, offset)
if identifier != 2 or signer_len or key_id_len or any(padding) or not 0 < size < offset:
    raise SystemExit("Invalid PKCS#7 module signature trailer")

content, signature = map(Path, sys.argv[1:])
content.write_bytes(module[:offset - size])
signature.write_bytes(module[offset - size:offset])

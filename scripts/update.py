#!/usr/bin/env python3
"""Update pinned CachyOS EAC package sources and kernel config from CachyOS repo metadata."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

DEFAULT_REPO_URL = "https://cdn.cachyos.org/repo/x86_64/cachyos"
USER_AGENT = "eac-nix-updater/1.0"
PACKAGE_MAP = {
    "kernel": "linux-cachyos-eac",
    "nvidia": "linux-cachyos-eac-nvidia-open",
    "boot": "systemd-boot-cachyos-signed",
    "ca": "cachyos-eac-signing-key",
}
CONFIG_RE = re.compile(r"^CONFIG_([A-Z0-9_]+)=(y|m|[0-9]+)$")


@dataclass(frozen=True)
class ArchiveSource:
    name: str
    hash: str
    signature_hash: str


@dataclass(frozen=True)
class CurrentSources:
    release: str | None
    driver_version: str | None
    driver_hash: str | None
    archives: dict[str, ArchiveSource]


def run(cmd: list[str], *, input_bytes: bytes | None = None) -> bytes:
    proc = subprocess.run(cmd, input=input_bytes, capture_output=True, check=False)
    if proc.returncode != 0:
        stderr = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"Command {' '.join(cmd)} failed ({proc.returncode}): {stderr}")
    return proc.stdout


def fetch_bytes(url: str, timeout: int = 60) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def download_sha256(urls: list[str], dest: Path, timeout: int = 300) -> str:
    last_err: Exception | None = None
    for url in urls:
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        try:
            digest = hashlib.sha256()
            with urllib.request.urlopen(req, timeout=timeout) as resp, dest.open("wb") as fh:
                while chunk := resp.read(1024 * 1024):
                    digest.update(chunk)
                    fh.write(chunk)
            return digest.hexdigest()
        except (urllib.error.URLError, TimeoutError, OSError) as err:
            last_err = err
    raise RuntimeError(f"Failed to download {urls}: {last_err}")


def parse_desc(content: str) -> dict[str, list[str]]:
    sections: dict[str, list[str]] = {}
    current: str | None = None
    for raw_line in content.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("%") and line.endswith("%"):
            current = line[1:-1]
            sections.setdefault(current, [])
        elif current is not None:
            sections[current].append(line)
    return sections


def load_repo_packages(repo_url: str) -> dict[str, dict[str, list[str]]]:
    db_bytes = fetch_bytes(f"{repo_url.rstrip('/')}/cachyos.db")
    wanted = set(PACKAGE_MAP.values())
    found: dict[str, dict[str, list[str]]] = {}
    with tarfile.open(fileobj=io.BytesIO(db_bytes), mode="r:*") as tf:
        for member in tf.getmembers():
            if not member.name.endswith("/desc"):
                continue
            fh = tf.extractfile(member)
            if fh is None:
                continue
            desc = parse_desc(fh.read().decode("utf-8", errors="replace"))
            name = (desc.get("NAME") or [None])[0]
            if name in wanted:
                found[name] = desc
    missing = wanted - found.keys()
    if missing:
        raise RuntimeError(f"Missing packages in cachyos.db: {', '.join(sorted(missing))}")
    return found


def parse_current_sources(path: Path) -> CurrentSources:
    if not path.is_file():
        return CurrentSources(None, None, None, {})
    text = path.read_text(encoding="utf-8")

    def extract_top(key: str) -> str | None:
        m = re.search(rf'^\s*{re.escape(key)}\s*=\s*"([^"]+)";', text, re.MULTILINE)
        return m.group(1) if m else None

    archives: dict[str, ArchiveSource] = {}
    for key in PACKAGE_MAP:
        block = re.search(
            rf'^\s*{re.escape(key)}\s*=\s*\{{(.*?)\n\s*\}};',
            text,
            re.MULTILINE | re.DOTALL,
        )
        if not block:
            continue
        body = block.group(1)
        name_m = re.search(r'name\s*=\s*"([^"]+)";', body)
        hash_m = re.search(r'hash\s*=\s*"([^"]+)";', body)
        sig_m = re.search(r'signatureHash\s*=\s*"([^"]+)";', body)
        if name_m and hash_m and sig_m:
            archives[key] = ArchiveSource(name_m.group(1), hash_m.group(1), sig_m.group(1))

    return CurrentSources(
        release=extract_top("release"),
        driver_version=extract_top("driverVersion"),
        driver_hash=extract_top("driverHash"),
        archives=archives,
    )


def verify_pe_signature(pe_path: Path, ca_crt: Path) -> None:
    listing = run(["sbverify", "--list", str(pe_path)]).decode("utf-8", errors="replace")
    sig_count = sum(1 for line in listing.splitlines() if re.match(r"^signature [0-9]", line))
    if sig_count != 1:
        raise RuntimeError(f"Expected 1 PE signature in {pe_path}, found {sig_count}")
    run(["sbverify", "--cert", str(ca_crt), str(pe_path)])


def extract_ca_fingerprint(ca_dir: Path) -> tuple[str, Path]:
    crt = ca_dir / "usr/share/cachyos-eac/cachyos-eac-ca.crt"
    der = ca_dir / "usr/share/cachyos-eac/cachyos-eac-ca.der"
    if not crt.is_file() or not der.is_file():
        raise RuntimeError("Missing cachyos-eac-ca.{crt,der} in CA archive")
    fingerprints: list[str] = []
    for file_path, inform in ((crt, "PEM"), (der, "DER")):
        out = run(
            [
                "openssl",
                "x509",
                "-in",
                str(file_path),
                "-inform",
                inform,
                "-noout",
                "-fingerprint",
                "-sha256",
            ]
        ).decode("utf-8")
        _, _, fp = out.strip().partition("=")
        if not fp:
            raise RuntimeError(f"Unexpected openssl fingerprint output: {out!r}")
        fingerprints.append(fp)
    if fingerprints[0] != fingerprints[1]:
        raise RuntimeError(f"CRT and DER fingerprints differ: {fingerprints[0]} vs {fingerprints[1]}")
    return fingerprints[0], crt


def extract_kernel_features(vmlinuz_path: Path) -> str:
    data = vmlinuz_path.read_bytes()
    start = data.find(b"IKCFG_ST")
    if start < 0:
        raise RuntimeError(f"IKCFG_ST marker not found in {vmlinuz_path}")
    end = data.find(b"IKCFG_ED", start)
    if end < 0:
        raise RuntimeError(f"IKCFG_ED marker not found in {vmlinuz_path}")
    raw_config = gzip.decompress(data[start + len(b"IKCFG_ST") : end]).decode("utf-8")
    features: list[str] = []
    for line in raw_config.splitlines():
        match = CONFIG_RE.match(line)
        if match:
            features.append(f"{match.group(1)}={match.group(2)}")
    if not features:
        raise RuntimeError("No CONFIG_* features extracted from kernel image")
    return "\n".join(features) + "\n"


def extract_module_key(
    nvidia_dir: Path,
    release: str,
    driver_version: str,
    module_sig_script: Path,
) -> str:
    extramodules = nvidia_dir / "usr/lib/modules" / release / "extramodules"
    modules = sorted(extramodules.glob("*.ko.zst"))
    if not modules:
        raise RuntimeError(f"No .ko.zst modules found in {extramodules}")

    serials: set[str] = set()
    for module in modules:
        mod_version = run(["modinfo", "-F", "version", str(module)]).decode("utf-8").strip()
        if mod_version != driver_version:
            raise RuntimeError(
                f"Module {module.name} version {mod_version!r} != expected {driver_version!r}"
            )
        vermagic = run(["modinfo", "-F", "vermagic", str(module)]).decode("utf-8").strip()
        if vermagic.split(" ", 1)[0] != release:
            raise RuntimeError(f"Module {module.name} vermagic {vermagic!r} != {release!r}")

        decompressed = run(["zstd", "-dc", "--", str(module)])
        sig_der = run([sys.executable, str(module_sig_script)], input_bytes=decompressed)
        cms_text = run(
            ["openssl", "cms", "-cmsout", "-print", "-inform", "DER"],
            input_bytes=sig_der,
        ).decode("utf-8")
        match = re.search(r"^\s*serialNumber:\s*0x([0-9A-Fa-f]+)\s*$", cms_text, re.MULTILINE)
        if not match:
            raise RuntimeError(f"Missing serialNumber in CMS signature of {module.name}")
        raw_hex = match.group(1)
        if len(raw_hex) % 2 != 0:
            raw_hex = "0" + raw_hex
        formatted = ":".join(raw_hex[i : i + 2] for i in range(0, len(raw_hex), 2))
        serials.add(formatted)

    if len(serials) != 1:
        raise RuntimeError(f"Inconsistent module signing serials across modules: {sorted(serials)}")
    return next(iter(serials))


def render_sources_nix(
    *,
    release: str,
    driver_version: str,
    driver_hash: str,
    module_key: str,
    ca_fingerprint: str,
    archives: dict[str, ArchiveSource],
) -> str:
    lines = [
        "{",
        f'  release = "{release}";',
        f'  driverVersion = "{driver_version}";',
        f"  # NVIDIA .run checksum from download.nvidia.com ({driver_version}).",
        f'  driverHash = "{driver_hash}";',
        f'  moduleKey = "{module_key}";',
        f'  caFingerprint = "{ca_fingerprint}";',
        "  archives = {",
    ]
    for key in ("kernel", "nvidia", "boot", "ca"):
        src = archives[key]
        lines.extend(
            [
                f"    {key} = {{",
                f'      name = "{src.name}";',
                f'      hash = "{src.hash}";',
                f'      signatureHash = "{src.signature_hash}";',
                "    };",
            ]
        )
    lines.extend(["  };", "}", ""])
    return "\n".join(lines)


def write_atomic(path: Path, content: str) -> None:
    tmp_fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(tmp_fd, "w", encoding="utf-8") as fh:
            fh.write(content)
        Path(tmp_name).replace(path)
    except Exception:
        Path(tmp_name).unlink(missing_ok=True)
        raise


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, default=Path.cwd(), help="Path to eac-nix repo root")
    parser.add_argument("--repo-url", default=DEFAULT_REPO_URL, help="CachyOS repo base URL")
    parser.add_argument("--force", action="store_true", help="Re-verify and rewrite even if unchanged")
    parser.add_argument(
        "--verify-driver",
        action="store_true",
        help="Re-download NVIDIA .run installer even if driverVersion matches",
    )
    args = parser.parse_args()

    repo = args.repo.resolve()
    sources_path = repo / "packages/sources.nix"
    features_path = repo / "packages/kernel-features.txt"
    keyring_path = repo / "packages/cachyos-release.gpg"
    module_sig_script = repo / "scripts/module-signature.py"

    for required in (keyring_path, module_sig_script):
        if not required.is_file():
            raise RuntimeError(f"Required repo file not found: {required}")

    current = parse_current_sources(sources_path)
    db = load_repo_packages(args.repo_url)

    kernel_ver = db[PACKAGE_MAP["kernel"]]["VERSION"][0]
    nvidia_deps = db[PACKAGE_MAP["nvidia"]].get("DEPENDS", [])
    expected_dep = f"{PACKAGE_MAP['kernel']}={kernel_ver}"
    if expected_dep not in nvidia_deps:
        raise RuntimeError(
            f"{PACKAGE_MAP['nvidia']} does not depend on {expected_dep}; "
            f"repo may be mid-sync ({nvidia_deps})"
        )

    driver_matches = [dep.split("=", 1)[1] for dep in nvidia_deps if dep.startswith("nvidia-utils=")]
    if len(driver_matches) != 1:
        raise RuntimeError(f"Expected one nvidia-utils=<ver> dependency, got: {nvidia_deps}")
    driver_version = driver_matches[0]

    pkg_meta: dict[str, tuple[str, str]] = {}
    for key, pkg_name in PACKAGE_MAP.items():
        filename = db[pkg_name]["FILENAME"][0]
        if not filename.endswith(".pkg.tar.zst"):
            raise RuntimeError(f"Unexpected filename for {pkg_name}: {filename}")
        pkg_hash = db[pkg_name]["SHA256SUM"][0].lower()
        pkg_meta[key] = (filename.removesuffix(".pkg.tar.zst"), pkg_hash)

    archives_match = (
        len(current.archives) == len(PACKAGE_MAP)
        and all(
            current.archives[k].name == pkg_meta[k][0] and current.archives[k].hash == pkg_meta[k][1]
            for k in PACKAGE_MAP
        )
    )
    if (
        not args.force
        and not args.verify_driver
        and archives_match
        and current.driver_version == driver_version
        and features_path.is_file()
    ):
        print(f"Already up to date ({current.release}, NVIDIA {driver_version}).")
        return 0

    with tempfile.TemporaryDirectory(prefix="eac-nix-update-") as tmp_str:
        tmp = Path(tmp_str)
        base_url = args.repo_url.rstrip("/")
        archives: dict[str, ArchiveSource] = {}
        extracted: dict[str, Path] = {}

        for key, (name, expected_hash) in pkg_meta.items():
            pkg_file = tmp / f"{name}.pkg.tar.zst"
            sig_file = tmp / f"{name}.pkg.tar.zst.sig"
            print(f"Fetching {name}...", file=sys.stderr)
            actual_hash = download_sha256([f"{base_url}/{pkg_file.name}"], pkg_file)
            if actual_hash != expected_hash:
                raise RuntimeError(
                    f"SHA-256 mismatch for {pkg_file.name}: got {actual_hash}, db has {expected_hash}"
                )
            sig_hash = download_sha256([f"{base_url}/{sig_file.name}"], sig_file)
            run(["gpgv", "--keyring", str(keyring_path), str(sig_file), str(pkg_file)])

            out_dir = tmp / f"unpack-{key}"
            out_dir.mkdir()
            run(["bsdtar", "-xf", str(pkg_file), "-C", str(out_dir), "usr"])
            extracted[key] = out_dir
            archives[key] = ArchiveSource(name=name, hash=actual_hash, signature_hash=sig_hash)

        ca_fingerprint, ca_crt = extract_ca_fingerprint(extracted["ca"])

        vmlinuz_matches = list((extracted["kernel"] / "usr/lib/modules").glob("*/vmlinuz"))
        if len(vmlinuz_matches) != 1:
            raise RuntimeError(f"Expected 1 vmlinuz in kernel package, found {vmlinuz_matches}")
        vmlinuz = vmlinuz_matches[0]
        release = vmlinuz.parent.name
        verify_pe_signature(vmlinuz, ca_crt)
        kernel_features = extract_kernel_features(vmlinuz)

        efi_loader = extracted["boot"] / "usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed"
        if not efi_loader.is_file():
            raise RuntimeError(f"Missing signed bootloader in boot package: {efi_loader}")
        verify_pe_signature(efi_loader, ca_crt)

        module_key = extract_module_key(
            extracted["nvidia"],
            release,
            driver_version,
            module_sig_script,
        )

        if (
            not args.verify_driver
            and current.driver_version == driver_version
            and current.driver_hash
        ):
            driver_hash = current.driver_hash
        else:
            run_name = f"NVIDIA-Linux-x86_64-{driver_version}.run"
            run_urls = [
                f"https://us.download.nvidia.com/XFree86/Linux-x86_64/{driver_version}/{run_name}",
                f"https://download.nvidia.com/XFree86/Linux-x86_64/{driver_version}/{run_name}",
            ]
            print(f"Fetching {run_name}...", file=sys.stderr)
            driver_hash = download_sha256(run_urls, tmp / run_name, timeout=600)

    rendered_sources = render_sources_nix(
        release=release,
        driver_version=driver_version,
        driver_hash=driver_hash,
        module_key=module_key,
        ca_fingerprint=ca_fingerprint,
        archives=archives,
    )
    write_atomic(sources_path, rendered_sources)
    write_atomic(features_path, kernel_features)
    print(f"Updated sources to {release} (NVIDIA {driver_version}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

"""Refresh the vendor pins using the signed CachyOS package repository."""

import base64
import hashlib
import io
import json
import re
import shlex
import subprocess
import tarfile
import tempfile
from pathlib import Path

import kernel_image

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "packages/sources.json"
KEYRING = ROOT / "packages/cachyos-release.gpg"
CDN = "https://cdn.cachyos.org/repo/x86_64/cachyos/"
RECIPE_PATH = "nvidia/nvidia-utils/PKGBUILD"
RECIPE_REPO = "CachyOS/CachyOS-PKGBUILDS"
PACKAGES = {
    "kernel": ("linux-cachyos-eac", "x86_64"),
    "nvidia": ("linux-cachyos-eac-nvidia-open", "x86_64"),
    "boot": ("systemd-boot-cachyos-signed", "x86_64"),
    "ca": ("cachyos-eac-signing-key", "any"),
}
SUFFIX = ".pkg.tar.zst"


def download(url, dest):
    status = run(
        "curl", "-q", "--fail", "--silent", "--show-error", "--retry", "3",
        "--max-time", "300", "--proto", "=https", "--output", dest,
        "--write-out", "%{http_code}", url, capture=True,
    )
    if status != b"200":
        raise ValueError(f"Unexpected HTTP response for {url}: {status.decode()}")
    return dest


def run(*args, capture=False):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE if capture else None).stdout


def verify(package, signature):
    run("gpgv", "--keyring", KEYRING, signature, package)


def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def read_database(db):
    result = {}
    wanted = {name for name, _ in PACKAGES.values()} | {"nvidia-utils"}
    with tarfile.open(fileobj=io.BytesIO(run("zstd", "-dc", db, capture=True))) as tar:
        for entry in tar:
            if not entry.isfile() or not entry.name.endswith("/desc"):
                continue
            fields = {}
            for section in tar.extractfile(entry).read().decode().strip().split("\n\n"):
                key, *values = section.splitlines()
                fields[key] = values
            name = value(fields, "%NAME%")
            if name in wanted:
                if name in result:
                    raise ValueError(f"Duplicate package in signed index: {name}")
                result[name] = fields
    return result


def value(fields, key):
    item, = fields[key]
    return item


def version_key(version):
    # All four package families use numeric versions and numeric pkgrel.
    # Reject a changed upstream scheme until its ordering has been reviewed.
    if not re.fullmatch(r"[0-9]+(?:[._][0-9]+)*-[0-9]+(?:\.[0-9]+)*", version):
        raise ValueError(f"Unsupported CachyOS package version: {version}")
    return tuple(tuple(map(int, re.split(r"[._]", part))) for part in version.split("-"))


def fetch_archive(fields, name, work, seed_store=True):
    filename = name + SUFFIX
    if value(fields, "%FILENAME%") != filename:
        raise ValueError(f"Unexpected package filename for {name}")
    archive = download(CDN + filename, work / filename)
    signature = download(CDN + filename + ".sig", work / (filename + ".sig"))
    sha256 = digest(archive)
    if sha256 != value(fields, "%SHA256SUM%"):
        raise ValueError(f"SHA-256 differs from signed index: {filename}")
    if signature.read_bytes() != base64.b64decode(value(fields, "%PGPSIG%"), validate=True):
        raise ValueError(f"Signature differs from signed index: {filename}")
    verify(archive, signature)
    # Seed the same flat fixed-output store paths used by packages/default.nix.
    if seed_store:
        run("nix-store", "--add-fixed", "sha256", archive, signature)
    return {"name": name, "hash": sha256, "signatureHash": digest(signature)}, archive


def nvidia_source_hash(version, fields, work):
    pkgver = value(fields, "%VERSION%")
    if not re.fullmatch(r"[0-9.]+-[0-9.]+", pkgver) or pkgver.rsplit("-", 1)[0] != version:
        raise ValueError(f"Matching CachyOS nvidia-utils is unavailable for {version}")
    _, archive = fetch_archive(fields, f"nvidia-utils-{pkgver}-x86_64", work, seed_store=False)
    build_info = run("bsdtar", "-xOf", archive, ".BUILDINFO", capture=True).decode()
    recipe_hash, = re.findall(r"^pkgbuild_sha256sum = ([a-f0-9]{64})$", build_info, re.M)

    api = f"https://api.github.com/repos/{RECIPE_REPO}/commits?path={RECIPE_PATH}&per_page=1"
    revision = json.loads(download(api, work / "commits.json").read_bytes())[0]["sha"]
    if not re.fullmatch(r"[a-f0-9]{40}", revision):
        raise ValueError("Invalid CachyOS recipe revision")
    url = f"https://raw.githubusercontent.com/{RECIPE_REPO}/{revision}/{RECIPE_PATH}"
    recipe = download(url, work / "PKGBUILD")
    if digest(recipe) != recipe_hash:
        raise ValueError("CachyOS NVIDIA recipe differs from signed package build metadata")

    # Read the literal arrays as data. Bind the hash to the exact installer
    # position so changes to the upstream source order are handled safely.
    text = recipe.read_text()
    if re.findall(r"^pkgver=([0-9.]+)$", text, re.M) != [version]:
        raise ValueError("CachyOS NVIDIA recipe version mismatch")
    sources, = re.findall(r"^source=\(([^()]*)\)", text, re.M)
    sums, = re.findall(r"^sha256sums=\(([^()]*)\)", text, re.M)
    files, hashes = shlex.split(sources), shlex.split(sums)
    expected = "https://us.download.nvidia.com/XFree86/Linux-x86_64/${pkgver}/${_pkg}.run"
    if (len(files) != len(hashes) or files.count(expected) != 1
            or re.findall(r'^_pkg="([^"]+)"$', text, re.M) != ["NVIDIA-Linux-x86_64-${pkgver}"]):
        raise ValueError("Unsupported CachyOS NVIDIA recipe")
    checksum = hashes[files.index(expected)]
    if not re.fullmatch(r"[a-f0-9]{64}", checksum):
        raise ValueError("No SHA-256 for the NVIDIA installer in the CachyOS recipe")
    return checksum, revision


def update(work):
    current = json.loads(SOURCES.read_bytes())
    db = download(CDN + "cachyos.db", work / "cachyos.db")
    verify(db, download(CDN + "cachyos.db.sig", work / "cachyos.db.sig"))
    index = read_database(db)
    kernel_version = value(index[PACKAGES["kernel"][0]], "%VERSION%")
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)+-[0-9]+(?:\.[0-9]+)*", kernel_version):
        raise ValueError(f"Unsupported kernel version: {kernel_version}")

    release = kernel_version + "-cachyos-eac"
    result = {**current, "release": release, "archives": current["archives"].copy()}
    features = None
    changed = False
    for key, (package, arch) in PACKAGES.items():
        fields = index[package]
        version = value(fields, "%VERSION%")
        name = f"{package}-{version}-{arch}"
        pinned = current["archives"][key]
        old = pinned["name"].removeprefix(package + "-").removesuffix("-" + arch)
        if version != old and version_key(version) <= version_key(old):
            raise ValueError(f"Refusing downgrade of {package} from {old} to {version}")
        listed_hash = value(fields, "%SHA256SUM%")
        signature_hash = hashlib.sha256(base64.b64decode(value(fields, "%PGPSIG%"), validate=True)).hexdigest()
        if (name, listed_hash, signature_hash) == (pinned["name"], pinned["hash"], pinned["signatureHash"]):
            continue
        if name == pinned["name"]:
            raise ValueError(f"CachyOS republished {name} with different bytes")
        result["archives"][key], archive = fetch_archive(fields, name, work)
        changed = True
        if key == "kernel":
            image = run("bsdtar", "-xOf", archive, f"usr/lib/modules/{release}/vmlinuz", capture=True)
            features = kernel_image.kernel_features(kernel_image.kernel_payload(image))
        if key == "nvidia":
            metadata = run("bsdtar", "-xOf", archive, ".PKGINFO", capture=True).decode()
            if f"depend = linux-cachyos-eac={kernel_version}" not in metadata.splitlines():
                raise ValueError("CachyOS NVIDIA modules require a different kernel")
            driver, = re.findall(r"^depend = nvidia-utils=([0-9]+(?:\.[0-9]+)+)$", metadata, re.M)
            if driver != current["driverVersion"]:
                result["driverVersion"] = driver
                result["driverHash"], result["driverRecipe"] = nvidia_source_hash(driver, index["nvidia-utils"], work)

    if value(index[PACKAGES["nvidia"][0]], "%VERSION%") != kernel_version:
        raise ValueError("CachyOS kernel and NVIDIA packages are out of sync")
    if not changed:
        print("CachyOS EAC pins are current.")
        return
    if features is not None:
        (SOURCES.parent / "kernel-features.txt").write_bytes(features)
    SOURCES.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="cachyos-eac-") as work:
        update(Path(work))

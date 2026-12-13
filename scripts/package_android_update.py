#!/usr/bin/env python3
"""Add a signed AttendX Android release to a Cloudflare Pages ZIP."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

CHUNK_BYTES = 2 * 1024 * 1024
MAX_UPDATE_BYTES = 150_000_000
MAX_PAGES_ASSET = 25 * 1024 * 1024
SIGNER = re.compile(r"Signer #\d+ certificate SHA-256 digest: ([0-9a-f]+)")
BADGING = re.compile(r"^package: name='in\.attendx\.attendx' versionCode='(\d+)' versionName='([^']+)'", re.M)


def android_metadata(apk, aapt, apksigner):
    signature = subprocess.check_output([apksigner, "verify", "--print-certs", str(apk)], text=True)
    signers = set(SIGNER.findall(signature))
    if not signers:
        raise ValueError("The APK has no verifiable signing certificate")
    badging = subprocess.check_output([aapt, "dump", "badging", str(apk)], text=True)
    package = BADGING.search(badging)
    if package is None:
        raise ValueError("The APK package must be in.attendx.attendx")
    return int(package[1]), package[2], signers


def package_release(web, apk, output, version, name):
    size = apk.stat().st_size
    if not 1 <= size <= MAX_UPDATE_BYTES:
        raise ValueError("APK exceeds AttendX’s download size limit")
    if not 1 <= version <= 2_147_483_647 or not re.fullmatch(r"[0-9][a-zA-Z0-9.+-]{0,31}", name):
        raise ValueError("Unsupported Android version")
    if output.resolve() == web.resolve():
        raise ValueError("Give the new ZIP its own path")
    manifest = {"schema": 1, "versionCode": version, "versionName": name, "bytes": size}
    digest = hashlib.sha256()
    chunks = []
    with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as temporary:
        pending = Path(temporary.name)
    try:
        with ZipFile(web) as source, ZipFile(pending, "w") as target:
            if not {"index.html", "manifest.json"}.issubset(source.namelist()):
                raise ValueError("The input must be the deployable AttendX web ZIP")
            for item in source.infolist():
                if item.filename.startswith("android/") or item.filename == "_headers":
                    continue
                if item.file_size > MAX_PAGES_ASSET:
                    raise ValueError(f"Web asset exceeds the Pages limit: {item.filename}")
                target.writestr(item, source.read(item))
            with apk.open("rb") as stream:
                while block := stream.read(CHUNK_BYTES):
                    digest.update(block)
                    path = f"android/releases/{version}/chunk-{len(chunks) + 1}.bin"
                    target.writestr(path, block, compress_type=ZIP_STORED)
                    chunks.append(path)
            manifest.update(parts=len(chunks), sha256=digest.hexdigest())
            target.writestr("android/latest.json", json.dumps(manifest) + "\n", compress_type=ZIP_DEFLATED)
            previous = source.read("_headers").decode() if "_headers" in source.namelist() else ""
            if "/android/latest.json" in previous:
                raise ValueError("Provide the base web package before adding Android update headers")
            target.writestr(
                "_headers",
                previous.rstrip() + "\n\n/android/latest.json\n  Cache-Control: no-store\n\n"
                "/android/releases/*\n  Cache-Control: public, max-age=31536000, immutable\n",
            )
            if len(target.namelist()) > 1000:
                raise ValueError("This package exceeds the Pages direct upload file count")
        with ZipFile(pending) as archive:
            if archive.testzip():
                raise ValueError("Deployment ZIP verification failed")
            rebuilt = hashlib.sha256()
            for chunk in chunks:
                rebuilt.update(archive.read(chunk))
            if rebuilt.hexdigest() != manifest["sha256"]:
                raise ValueError("The packaged APK bytes do not match")
        pending.replace(output)
    finally:
        pending.unlink(missing_ok=True)
    print(f"Packaged Android {name} (build {version}) in {len(chunks)} chunks. SHA-256 {manifest['sha256']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("web_zip", type=Path)
    parser.add_argument("signed_apk", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--previous", type=Path, required=True, help="Last signed APK distributed to students")
    parser.add_argument("--aapt", default="aapt")
    parser.add_argument("--apksigner", default="apksigner")
    args = parser.parse_args()
    version, name, signers = android_metadata(args.signed_apk, args.aapt, args.apksigner)
    last_version, _, last_signers = android_metadata(args.previous, args.aapt, args.apksigner)
    if version <= last_version or signers != last_signers:
        raise ValueError("The new APK must have a higher version code and the same signer as the previous APK")
    package_release(args.web_zip, args.signed_apk, args.output, version, name)


if __name__ == "__main__":
    main()

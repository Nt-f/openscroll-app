"""Writes a release's latest.json: its build, each platform's file, and the
release key's signature over them, which is what an installed copy trusts
(app/lib/state/app_update.dart, AppUpdate.statement).

  release_manifest.py <dir of files> <version> <build> <private key .pem>
"""

import base64
import datetime
import hashlib
import json
import pathlib
import subprocess
import sys

# The names the app asks for its file by, and the names the site links to.
FILES = {
    "android-arm": "OpenScroll-armv7.apk",
    "android-arm64": "OpenScroll-arm64.apk",
    "linux": "OpenScroll-x86_64.AppImage",
    # The disk image is for a person; an update is unpacked from the zip.
    "macos": "OpenScroll-macOS.zip",
    "windows": "OpenScroll-Setup.exe",
}


def main() -> None:
    folder, version, build, key = pathlib.Path(sys.argv[1]), sys.argv[2], int(sys.argv[3]), sys.argv[4]
    files = {}
    for platform, name in sorted(FILES.items()):
        data = (folder / name).read_bytes()
        files[platform] = {"name": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
    lines = [f"{p} {f['name']} {f['size']} {f['sha256']}" for p, f in files.items()]
    statement = "\n".join(["openscroll-app", str(build), version, *lines, ""])
    signed = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=statement.encode(), stdout=subprocess.PIPE, check=True)
    manifest = {
        "build": build,
        "version": version,
        "published": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "files": files,
        "signature": base64.b64encode(signed.stdout).decode(),
    }
    (folder / "latest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(statement)


if __name__ == "__main__":
    main()

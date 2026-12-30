"""Makes the zip that running apps update themselves with, and latest.json.
Run: python release.py. The same files always give the same zip."""
import hashlib
import io
import json
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from hmu import update  # noqa: E402


def files():
    """What the app consists of; line ends as they are in a zip from GitHub."""
    found = [HERE / update.START, HERE / "README.md", *HERE.glob("*.bat"), *(HERE / "hmu").glob("*.py")]
    out = {p.relative_to(HERE).as_posix(): p.read_bytes().replace(b"\r\n", b"\n") for p in found}
    out["LICENSE"] = (HERE.parent / "LICENSE").read_bytes().replace(b"\r\n", b"\n")
    return {n: d.replace(b"\n", b"\r\n") if n.endswith(".bat") else d for n, d in sorted(out.items())}


def pack(contents):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in contents.items():
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 0
            z.writestr(info, data)
    return out.getvalue()


def main():
    contents = files()
    version, data = update.version_of(contents), pack(contents)
    name = f"Howmuchusage-{version}-windows.zip"
    if len(data) > update.MOST_BYTES:
        sys.exit("Larger than the apps out there accept.")
    target = HERE.parent / "Downloads" / name
    if target.exists() and update.unpack(target.read_bytes()) != update.unpack(data):
        sys.exit(f"{name} exists with other contents. Raise VERSION in hmu/providers.py.")
    if not target.exists():
        target.write_bytes(data)
    manifest = {"version": version, "zip": name, "sha256": hashlib.sha256(target.read_bytes()).hexdigest()}
    (HERE / "latest.json").write_bytes(json.dumps(manifest, separators=(",", ":")).encode() + b"\n")
    print(f"{target}\n{len(data)} bytes, {len(contents)} files")


if __name__ == "__main__":
    main()

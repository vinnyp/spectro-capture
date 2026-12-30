"""Shared vendor evidence matching and packaged Mach-O/archive inspection."""
from pathlib import Path
import re
import subprocess

# A name that starts with "unix" is not a vendor name: SQLite has unixDeviceCharacteristics.
# "Nix Toolkit" is approved wording for the vendor's own app (Collection Mode mark labels);
# no symbol can contain that space.
VENDOR_PATTERN = r"(?<!\bu)(?<!\b_u)nix(?:universal|device|sensor|sdk)|\b_?Nix(?! Toolkit\b)\w*|nix[_-]?(?:sensor|sdk)|sample[_ ]?list"
VENDOR = re.compile(VENDOR_PATTERN, re.I)
MACHO_MAGICS = {b'\xcf\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xca\xfe\xba\xbe',
                b'\xbe\xba\xfe\xca', b'\xca\xfe\xba\xbf', b'\xbf\xba\xfe\xca',
                b'\xce\xfa\xed\xfe', b'\xfe\xed\xfa\xce'}


def symbols(path):
    # Rust objects include newer embedded bitcode. Inspect their native symbol
    # tables rather than asking Xcode to parse that optional compiler payload.
    return subprocess.check_output(["xcrun", "nm", "--no-llvm-bc", "-a", str(path)],
                                   text=True, stderr=subprocess.STDOUT)


def vendor_errors(paths):
    errors = []
    count = 0
    for root in paths:
        root = Path(root)
        if not root.exists():
            raise ValueError(f"missing product: {root}")
        for path in ([root] if root.is_file() else sorted(root.rglob("*"))):
            if VENDOR.search(path.name):
                errors.append(f"vendor product forbidden: {path}")
            if not path.is_file():
                continue
            with path.open("rb") as stream:
                magic = stream.read(8)
            if magic[:4] not in MACHO_MAGICS and magic != b"!<arch>\n":
                continue
            count += 1
            for match in sorted(set(VENDOR.findall(symbols(path)))):
                errors.append(f"vendor symbol in {path}: {match}")
    if not count:
        errors.append("no packaged binaries found")
    return errors

"""Commit a verified build on the same macOS volume, preserving the old one on failure."""
import ctypes
import os
from pathlib import Path
import plistlib
import sys

source, target = map(Path, sys.argv[1:])
if source.name != "Tipus.app" or target.name != source.name or source.resolve() == target.resolve():
    raise SystemExit("Caminhos de montagem inválidos.")
existed = os.path.lexists(target)
for directory in (source, target):
    if directory.is_symlink():
        raise SystemExit("O pacote não pode ser um link simbólico.")
    if directory.exists():
        info = plistlib.loads((directory / "Contents/Info.plist").read_bytes())
        if info.get("CFBundleName") != "Tipus" or info.get("CFBundleExecutable") not in ("Tipus", "GlyphsStudio"):
            raise SystemExit("O destino não é uma compilação do Tipus.")

# Darwin sys/stdio.h. On success the old bundle stays in the caller's staging
# directory. A racing creation at a previously free destination must fail.
RENAME_SWAP, RENAME_EXCL = 2, 4
rename = ctypes.CDLL(None, use_errno=True).renamex_np
rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
rename.restype = ctypes.c_int
if rename(os.fsencode(source), os.fsencode(target), RENAME_SWAP if existed else RENAME_EXCL):
    code = ctypes.get_errno()
    raise OSError(code, os.strerror(code), str(target))

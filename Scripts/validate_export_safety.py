"""Run with python3 Scripts/validate_export_safety.py .build/debug/TipusExport [--volumes].

Only --volumes creates and mounts disposable sparse images on macOS.
"""
from contextlib import contextmanager
from pathlib import Path
import argparse
import hashlib
import os
import shutil
import signal
import subprocess
import tempfile
import time


SAMPLE = """{
.formatVersion = 3;
familyName = TipusProbe;
fontMaster = ({id = Regular; name = Regular;});
glyphs = ({glyphname = A; unicode = 65; layers = ({layerId = Regular; width = WIDTH;
shapes = ({closed = 1; nodes = ((0,0,l),(220,620,l),(440,0,l));});});});
unitsPerEm = 1000;
}"""


def inventory(folder):
    return {p.relative_to(folder): hashlib.sha256(p.read_bytes()).digest()
            for p in folder.rglob("*") if p.is_file() and not p.name.startswith("._")}


def verify_files(cli, inputs, folder):
    for ext in ("glyphs", "ufo", "glyphspackage", "ttf", "designspace"):
        dest = folder / ext
        dest.mkdir()
        args = (["--out", dest, "--backend", "native", "--overlaps", "keep"] if ext == "ttf"
                else ["--save", dest / ("Probe." + ext)])
        before = {}
        for source in inputs:
            subprocess.run([cli, source, *args], check=True, timeout=30, stdout=subprocess.DEVNULL)
            after = inventory(dest)
            assert after and after != before, (ext, after)
            if before:
                assert before.keys() == after.keys(), (ext, "unexpected extra files")
            before = after
        if ext == "ttf":
            # The second member of the batch cannot replace a directory.
            # Roll back the TTF even on a volume without RENAME_SWAP.
            conflict = next(dest.glob("*.ttf")).with_suffix(".eot")
            conflict.mkdir()
            failure = subprocess.run([cli, inputs[0], *args, "--flavors", "plain,eot"],
                                     timeout=30, capture_output=True)
            assert failure.returncode == 1 and b"Destino incompat" in failure.stderr, failure
            assert conflict.is_dir() and inventory(dest) == before
        assert not list(dest.rglob(".tipus-*")), dest
    print("pass", folder.name, "create, overwrite, multi-file rollback and cleanup", flush=True)


@contextmanager
def mounted(root, name, fs):
    volume = root / name
    volume.mkdir()
    image = root / (name + ".sparseimage")
    tool = "/usr/bin/hdiutil"
    subprocess.run([tool, "create", "-quiet", "-type", "SPARSE", "-size", "256m",
                    "-fs", fs, "-volname", "TIPUS" + name, image], timeout=60, check=True)
    try:
        subprocess.run([tool, "attach", "-nobrowse", "-noautoopen", "-mountpoint", volume, image],
                       timeout=60, check=True, stdout=subprocess.DEVNULL)
        assert volume.is_mount()
        yield volume
    finally:
        for _ in range(3):
            if not volume.is_mount():
                break
            subprocess.run([tool, "detach", volume], timeout=40, stdout=subprocess.DEVNULL)
            time.sleep(0.4)
        if volume.is_mount():
            raise RuntimeError(f"Could not unmount {volume}")


def verify_interrupts(cli, source, root):
    dest = root / "ttf"
    original = inventory(dest)
    probe = root / "probe"
    marker = root / "running"
    # Even a subprocess ignoring TERM and holding the pipe open must stop.
    probe.write_text("""#!/bin/sh
test "$1 $2 $3" = "-I -B -c" || exit 2
case "$PHASE $4" in
    "build import fontmake"|"build import pathops"|"woff import fontTools.feaLib") exit 0 ;;
    "probe import fontmake"|"build "*runpy*|"woff "*WOFF2FlavorData*) ;;
    *) exit 3 ;;
esac
trap '' TERM
/bin/sleep 12 &
echo "$$ $!" > "$TMPDIR/running"
wait
""")
    probe.chmod(0o700)
    env = dict(os.environ, TMPDIR=str(root))
    for phase, cancel in (("probe", False), ("build", True), ("woff", True)):
        env["PHASE"] = phase
        marker.unlink(missing_ok=True)
        cmd = [cli, source, "--out", dest, "--python", probe, "--timeout", "5" if cancel else "1.2"]
        if phase == "woff":
            cmd += ["--backend", "native", "--flavors", "plain,woff2"]
        with subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
            start = time.monotonic()
            while not marker.exists() and proc.poll() is None and time.monotonic() - start < 3:
                time.sleep(0.02)
            if cancel and proc.poll() is None:
                proc.send_signal(signal.SIGINT)
            try:
                _, error = proc.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                raise
            assert marker.exists(), (phase, cmd, error)
            assert proc.returncode == (130 if cancel else 1), (proc.returncode, error)
            assert (b"cancelada" if cancel else b"tempo limite") in error, error
        for pid in map(int, marker.read_text().split()):
            for _ in range(20):
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.05)
            else:
                raise AssertionError(f"Child {pid} still running")
        assert inventory(dest) == original and not list(dest.glob(".tipus-*"))
        assert not list(root.glob("tipus-export-*"))
    print("pass timeout, Ctrl+C during fontmake and WOFF2, child termination and output preservation", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("cli", type=Path)
    parser.add_argument("--volumes", action="store_true")
    args = parser.parse_args()
    cli = args.cli.resolve()
    root = Path(tempfile.mkdtemp(prefix="Tipus-Safety-")).resolve()
    try:
        inputs = [root / f"test{i}.glyphs" for i in range(2)]
        for i, path in enumerate(inputs):
            path.write_text(SAMPLE.replace("WIDTH", str(500 + i * 25)))
        verify_files(cli, inputs, root)
        verify_interrupts(cli, inputs[0], root)
        if args.volumes:
            for name, fs in (("EX", "ExFAT"), ("HFS", "HFS+"), ("FAT", "MS-DOS FAT32")):
                with mounted(root, name, fs) as volume:
                    verify_files(cli, inputs, volume)
    finally:
        if not any(p.is_mount() for p in root.iterdir()):
            shutil.rmtree(root)

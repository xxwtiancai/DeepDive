"""Check a changed app against the prior build's designated requirement, without launching it."""

import shutil
import subprocess
import tempfile
from pathlib import Path


def output(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, text=True)


def signature(app):
    report = output("codesign", "-d", "-vvvv", "-r-", app)
    requirement = next(line for line in report.splitlines() if "designated =>" in line)
    digest = next(line for line in report.splitlines() if line.startswith("CDHash="))
    return requirement.split("=>", 1)[1].strip(), digest


def main():
    original = Path(output("bash", "tools/app.sh", "--path").strip())
    requirement, digest = signature(original)
    if "certificate leaf" not in requirement or "cdhash" in requirement:
        raise RuntimeError("Test requires the local development signing identity")
    before = output("security", "list-keychains", "-d", "user")
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / original.name
        shutil.copytree(original, copy)
        (copy / "Contents/Resources/fixture.txt").write_text("different sealed content")
        subprocess.run(["bash", "tools/sign-app.sh", copy], check=True)
        updated, changed = signature(copy)
        if updated != requirement or digest == changed:
            raise RuntimeError("Expected a different build with the same designated requirement")
        output("codesign", "--verify", "--strict", "-R=" + requirement, copy)
    if before != output("security", "list-keychains", "-d", "user"):
        raise RuntimeError("Keychain search list changed")
    print("Changed CDHash, stable identity, prior requirement satisfied, keychain list unchanged")


if __name__ == "__main__":
    main()

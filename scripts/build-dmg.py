# /// script
# requires-python = ">=3.11"
# dependencies = ["dmgbuild==2.0.0"]
# ///
"""uv run scripts/build-dmg.py Fommi.app sky.png Installer.dmg

Use a light 16:10 illustration at least 1408 x 880. Keep artwork and
generated installers outside Git. The input app is copied without re-signing.
"""
import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

from dmgbuild import build_dmg


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("sky", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    app = args.app.resolve()
    output = args.output.absolute()
    if not output.parent.is_dir():
        parser.error("Choose an existing output directory.")
    if output.suffix != ".dmg" or os.path.lexists(output) or app in output.resolve().parents:
        parser.error("Choose a new .dmg path outside the app.")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != "dev.terrytan.Fommi" or app.name != "Fommi.app":
        parser.error("Expected the Fommi Mac app.")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    version = info["CFBundleShortVersionString"]
    minimum = info["LSMinimumSystemVersion"].removesuffix(".0")
    with tempfile.TemporaryDirectory(dir=output.parent) as folder:
        image = Path(folder) / "Installer.dmg"
        subprocess.run(["swift", Path(__file__).with_name("installer.swift"),
                        args.sky, folder, version, minimum], check=True)
        build_dmg(str(image), "Fommi Installer", settings={
            "files": [str(app)],
            "symlinks": {"Applications": "/Applications"},
            "icon": str(app / "Contents/Resources/Fommi.icns"),
            "background": str(Path(folder) / "window.tiff"),
            "window_rect": ((200, 140), (640, 440)),
            "icon_locations": {
                "Fommi.app": (170, 214), "Applications": (470, 214),
                # Keep artwork below the fold when Finder shows hidden files.
                ".background.tiff": (170, 520), ".VolumeIcon.icns": (470, 520),
            },
            "icon_size": 96.0,
            "text_size": 13.0,
        })
        subprocess.run(["hdiutil", "verify", "-quiet", image], check=True)
        os.link(image, output)  # Publish only a complete image and never replace an existing file.


if __name__ == "__main__":
    main()

"""Write/read the Finder layout without controlling Finder or requiring TCC access."""
from pathlib import Path
import struct
import sys
from ds_store import DSStore
from mac_alias import Alias

POSITIONS = {"brwsr.app": (170, 212), "Applications": (550, 212)}
WINDOW = "{{240, 180}, {720, 436}}"
BACKGROUND = ".background/brwsr.tiff"


def write(mount):
    picture = Alias.for_file(str(mount / BACKGROUND))
    # Never embed a machine-specific mount point or absolute staging path.
    picture.volume.posix_path = b"/Volumes/brwsr"
    window = {
        "WindowBounds": WINDOW, "ShowStatusBar": False, "ShowTabView": False,
        "ShowToolbar": False, "ShowSidebar": False, "ShowPathbar": False,
        "ContainerShowSidebar": False, "PreviewPaneVisibility": False,
        "SidebarWidth": 0, "ShowPreviewPane": False,
    }
    options = {
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": picture.to_bytes(),
        "iconSize": 108.0, "arrangeBy": "none", "labelOnBottom": True, "textSize": 13.0,
        "showIconPreview": True, "showItemInfo": False, "gridSpacing": 100.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 0.98, "backgroundColorBlue": 0.97,
    }
    with DSStore.open(str(mount / ".DS_Store"), "w+") as d:
        d["."]["bwsp"] = window
        d["."]["icvp"] = options
        d["."]["vSrn"] = ("long", 1)
        d["."]["icvl"] = ("type", b"icnv")
        for item, position in POSITIONS.items():
            d[item]["Iloc"] = position


def verify(mount):
    with DSStore.open(str(mount / ".DS_Store"), "r") as d:
        assert d["."]["bwsp"]["WindowBounds"] == WINDOW
        assert d["."]["icvl"] == (b"type", b"icnv")
        options = d["."]["icvp"]
        assert options["backgroundType"] == 2 and options["arrangeBy"] == "none"
        alias = Alias.from_bytes(options["backgroundImageAlias"])
        assert alias.volume.posix_path == "/Volumes/brwsr"
        assert alias.target.posix_path == "/" + BACKGROUND
        assert (mount / BACKGROUND).stat().st_ino == alias.target.cnid
        for item, position in POSITIONS.items():
            assert d[item]["Iloc"] == position
    raw = (mount / BACKGROUND).read_bytes()
    assert raw[:4] == b"II*\x00"
    fields = {a: b for a, _, _, b in struct.iter_unpack("<HHII", raw[10:10 + 13 * 12])}
    assert (fields[256], fields[257]) == (1440, 872)
    for resolution in (282, 283):
        assert struct.unpack_from("<II", raw, fields[resolution]) == (144, 1)
    assert (mount / "Applications").is_symlink()
    assert (mount / "Applications").readlink() == Path("/Applications")
    assert (mount / "brwsr.app/Contents/MacOS/brwsr").is_file()
    assert not any(name.startswith(("/Users/", "/private/")) for name in (alias.volume.posix_path, alias.target.posix_path))
    print("PASS Finder layout · brwsr.app → Applications · 720×436 pt @2x")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run without -O so installer checks cannot be skipped.")
    command, path = sys.argv[1:3]
    target = Path(path).resolve(strict=True)
    if not target.is_mount() or target == Path("/"):
        raise ValueError("Expected the mounted installer volume")
    if command == "write":
        write(target)
    elif command != "verify":
        raise ValueError(command)
    verify(target)

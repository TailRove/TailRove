"""Write the Finder layout on the mounted HFS+ image, never on the user's desktop."""

import os
import stat
import sys
from pathlib import Path

# The packaging script supplies two verified, pure-Python wheels in a disposable folder.
wheels, operation, mount, app = sys.argv[1:]
sys.path.extend(str(p) for p in Path(wheels).glob("*.whl"))
import mac_alias as alias
from ds_store import DSStore

root = Path(mount)
art = root / ".background" / "MidnightRibbon.tiff"
store = root / ".DS_Store"
positions = {app: (185, 178), "Applications": (495, 178)}
bounds = "{{150, 150}, {680, 456}}"
volume = "/Volumes/TailRove"


def require(ok, message):
    if not ok:
        raise SystemExit("Installer layout: " + message)


require(os.path.ismount(root) and art.is_file(), "missing mounted background")
require((root / app).is_dir() and app.endswith(".app"), "missing application")
require(os.readlink(root / "Applications") == "/Applications", "wrong Applications link")

if operation == "write":
    # Finder resolves the volume by ID. Avoid encoding the private build path as a fallback.
    image = alias.Alias.for_file(str(art))
    image.volume.posix_path = volume.encode()
    bookmark = alias.Bookmark.for_file(str(art))
    bookmark[alias.kBookmarkVolumePath] = volume
    bookmark[alias.kBookmarkVolumeURL] = alias.URL("file://" + volume)
    with DSStore.open(str(store), "w+") as db:
        db["."]["vSrn"] = ("long", 1)
        db["."]["icvl"] = ("type", "icnv")
        db["."]["bwsp"] = dict(
            WindowBounds=bounds, ShowStatusBar=False, ShowToolbar=False, ShowPathbar=False, ShowPathBar=False,
            ShowSidebar=False, ContainerShowSidebar=False, PreviewPaneVisibility=False,
            ShowTabView=False, SidebarWidth=0,
        )
        db["."]["icvp"] = dict(
            viewOptionsVersion=1, backgroundType=2, backgroundImageAlias=image.to_bytes(),
            backgroundColorRed=0.08, backgroundColorGreen=0.04, backgroundColorBlue=0.13,
            arrangeBy="none", gridOffsetX=0.0, gridOffsetY=0.0, gridSpacing=100.0,
            iconSize=112.0, labelOnBottom=True, textSize=14.0, showItemInfo=False,
            showIconPreview=True, scrollPositionX=0.0, scrollPositionY=0.0,
        )
        db["."]["pBBk"] = bookmark
        for name, point in positions.items():
            db[name]["Iloc"] = point
        # Keep the layout clear even when Finder is set to reveal hidden files.
        db[art.parent.name]["Iloc"] = (820, 173)
else:
    require(operation == "verify", "unknown operation")

visible = {p.name for p in root.iterdir()
           if not p.name.startswith(".") and not (p.lstat().st_flags & stat.UF_HIDDEN)}
require(visible == set(positions), "unexpected visible items: " + repr(visible))
require(b"/private/tmp/" not in store.read_bytes(), "private mount path in Finder metadata")
with DSStore.open(str(store), "r") as db:
    require(db["."]["bwsp"]["WindowBounds"] == bounds, "unexpected window size")
    require(db["."]["icvp"]["backgroundType"] == 2, "missing Finder background")
    require(db["."]["pBBk"][alias.kBookmarkPath] == [art.parent.name, art.name], "incorrect background path")
    for name, point in positions.items():
        require(db[name]["Iloc"] == point, "unexpected position for " + name)

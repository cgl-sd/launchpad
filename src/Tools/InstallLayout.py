"""Set icon positions on the mounted Launchpad installer."""
import sys
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias, Bookmark, URL, kBookmarkVolumePath, kBookmarkVolumeURL

volume = Path(sys.argv[1])
background = str(volume / ".background.tiff")
alias = Alias.for_file(background)
bookmark = Bookmark.for_file(background)
# Store the portable volume path rather than the build machine's mount point.
path = "/Volumes/" + volume.name
alias.volume.posix_path = path.encode()
bookmark[kBookmarkVolumePath] = path
bookmark[kBookmarkVolumeURL] = URL("file://" + path)

with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
    root = store["."]
    root["vSrn"] = ("long", 1)
    root["icvl"] = ("type", b"icnv")
    root["bwsp"] = {
        "WindowBounds": "{{240, 180}, {520, 260}}",
        "ShowToolbar": False, "ShowSidebar": False, "ShowPathbar": False,
        "ShowStatusBar": False, "ShowTabView": False, "ContainerShowSidebar": False,
    }
    root["icvp"] = {
        "viewOptionsVersion": 1, "arrangeBy": "none",
        "backgroundType": 2, "backgroundImageAlias": alias.to_bytes(),
        "iconSize": 108.0, "textSize": 13.0, "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    root["pBBk"] = bookmark
    store["Launchpad.app"]["Iloc"] = (132, 116)
    store["Applications"]["Iloc"] = (388, 116)

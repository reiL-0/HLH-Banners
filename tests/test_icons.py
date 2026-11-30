"""Every icon the app asks for (ICON_NAMES in hlh_banners.lua) is in the package: a name without its file draws an empty badge in the game."""
import pathlib
import re

APP = pathlib.Path(__file__).resolve().parent.parent / "apps" / "lua" / "hlh_banners"


def test_every_icon_the_app_names_is_shipped():
    src = (APP / "hlh_banners.lua").read_text(encoding="utf-8")
    block = re.search(r"local ICON_NAMES = \{(.*?)\}", src, re.S).group(1)
    names = re.findall(r'"([a-z0-9-]+)"', block)
    assert "rolling-start" in names, "1.6.1: the rolling start banner"
    missing = [n for n in names if not (APP / "icons" / f"ico-{n}.png").is_file() or not (APP / "icons" / "2x" / f"ico-{n}.png").is_file()]   # (1.7: 64 px and 128 px)
    assert not missing, missing

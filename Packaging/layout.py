"""Finder の配置を変更するときだけ実行。通常のビルドでは生成済みデータを使う。
uv run --no-project --with ds-store==1.3.1 Packaging/layout.py
"""
from pathlib import Path

from ds_store import DSStore


with DSStore.open(str(Path(__file__).with_name("FinderLayout")), "w+") as store:
    store["."]["vSrn"] = ("long", 1)
    store["."]["icvl"] = ("type", b"icnv")
    store["."]["bwsp"] = {
        "WindowBounds": "{{180, 180}, {512, 244}}",
        "ShowStatusBar": False,
        "ShowToolbar": False,
        "ShowTabView": False,
        "ShowSidebar": False,
        "ShowPathbar": False,
        "ContainerShowSidebar": False,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1,
        "backgroundType": 0,
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
        "arrangeBy": "none",
        "iconSize": 96.0,
        "textSize": 13.0,
        "gridSpacing": 100.0,
        "labelOnBottom": True,
        "showIconPreview": True,
        "showItemInfo": False,
    }
    store["WhatGrew.app"]["Iloc"] = (136, 96)
    store["Applications"]["Iloc"] = (376, 96)

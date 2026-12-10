#!/usr/bin/python3 -s
"""Import a mouse drawing from Piper (libratbag's GUI, GPL-2.0) for Klutch's mouse view.

Usage: import_piper_mouse.py <vendor:product>      e.g. 046d:c08b (Logitech G502 HERO)

Downloads Piper's svg-lookup.ini and the matching SVG, keeps only the device drawing (drops Piper's leader
lines and LED markers), turns it into Klutch line art, and writes next to it a JSON with each button's box in
the SVG's coordinates plus which Linux event it sends. Output: ui/assets/mice/<svg name>.svg/.json, and the
lookup copied to ui/assets/mice/svg-lookup.ini so the UI can find drawings by USB id.
"""
import configparser
import json
import os
import sys
import urllib.request
import xml.etree.ElementTree as ET

from PyQt6.QtGui import QGuiApplication
from PyQt6.QtSvg import QSvgRenderer

BASE = "https://raw.githubusercontent.com/libratbag/piper/master/data/svgs/"
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "mice")
SVG_NS = "http://www.w3.org/2000/svg"
INK = "{http://www.inkscape.org/namespaces/inkscape}"

# What each Piper button index sends on Linux with the mouse's default (onboard) setup. Logitech's first five are
# the usual ones; the rest run onboard functions (DPI etc.) that Linux never sees unless reprogrammed.
LOGITECH = {0: ("BTN_LEFT", "Left click"), 1: ("BTN_RIGHT", "Right click"), 2: ("BTN_MIDDLE", "Middle click"),
            3: ("BTN_SIDE", "Back"), 4: ("BTN_EXTRA", "Forward")}
MODELS = {
    "logitech-g502.svg": {5: ("", "Sniper (G6)"), 6: ("", "DPI up (G8)"), 7: ("", "DPI down (G7)"),
                          8: ("", "DPI cycle (G9)"), 9: ("TILT_RIGHT", "Tilt right"), 10: ("TILT_LEFT", "Tilt left")},
}


def fetch(name):
    with urllib.request.urlopen(BASE + name) as r:
        return r.read()


def main():
    usb = sys.argv[1].lower()
    os.makedirs(OUT, exist_ok=True)
    lookup_text = fetch("svg-lookup.ini").decode()
    with open(os.path.join(OUT, "svg-lookup.ini"), "w") as f:
        f.write(lookup_text)
    ini = configparser.ConfigParser(interpolation=None)
    ini.read_string(lookup_text)
    section = next((s for s in ini.sections() if f"usb:{usb}" in ini[s].get("DeviceMatch", "").lower()), None)
    if not section:
        sys.exit(f"Piper has no drawing for usb:{usb}")
    svg_name = ini[section]["Svg"]
    raw = fetch(svg_name)

    ET.register_namespace("", SVG_NS)
    ET.register_namespace("inkscape", INK[1:-1])
    root = ET.fromstring(raw)
    # keep the device layer only: drop the leader-line and LED layers
    for parent in list(root.iter()):
        for child in list(parent):
            if child.get(INK + "label") in ("Buttons", "LEDs") or (child.get("id") or "").endswith(("-leader", "-path")):
                parent.remove(child)
    for el in root.iter():
        tag = el.tag.split("}")[1]
        if tag == "style":
            el.text = ""
        if tag in ("path", "circle", "polygon", "rect", "ellipse", "line", "polyline"):
            el.attrib.pop("class", None)
            el.set("style", "fill:none;stroke:#dcdcdc;stroke-width:0.8;stroke-linejoin:round;stroke-linecap:round")
    svg_out = os.path.join(OUT, svg_name)
    ET.ElementTree(root).write(svg_out)

    # button boxes in document coordinates
    app = QGuiApplication.instance() or QGuiApplication(["x"])
    r = QSvgRenderer(svg_out)
    vb = r.viewBoxF()
    names = {**LOGITECH, **MODELS.get(svg_name, {})}
    buttons = []
    for i in range(0, 32):
        el = f"button{i}"
        if not r.elementExists(el):
            continue
        box = r.transformForElement(el).mapRect(r.boundsOnElement(el))
        code, name = names.get(i, ("", f"Button {i}"))
        buttons.append({"id": el, "index": i, "code": code, "name": name,
                        "box": [round(box.x() - vb.x(), 1), round(box.y() - vb.y(), 1),
                                round(box.width(), 1), round(box.height(), 1)]})
    # one highlight file per button: the same drawing with only that button's shape, filled, so the UI can light
    # up exactly that part of the mouse (bounding boxes overlap, e.g. left click and the DPI buttons on a G502)
    base = svg_name.replace(".svg", "")
    for b in buttons:
        one = ET.fromstring(ET.tostring(root))
        for parent in list(one.iter()):
            for child in list(parent):
                tag = child.tag.split("}")[1]
                if tag in ("path", "circle", "polygon", "rect", "ellipse", "line", "polyline") and child.get("id") != b["id"]:
                    parent.remove(child)
        # yellow: selected/pressed; green: what the selected binding sends
        for colour, suffix, key in (("#f0b23e", "", "highlight"), ("#6fcf7f", "-send", "highlightSend")):
            for el in one.iter():
                if el.get("id") == b["id"]:
                    el.set("style", f"fill:{colour};fill-opacity:0.5;stroke:{colour};stroke-width:1.6;stroke-linejoin:round")
            b[key] = f"{base}-{b['id']}{suffix}.svg"
            ET.ElementTree(one).write(os.path.join(OUT, b[key]))
    # Where each button really is, row by row (from its rendered shape), so leader lines can end on the button
    # itself rather than on its bounding box: rows = [[y, x_first, x_last], ...] in drawing units, every 2 units.
    from PyQt6.QtGui import QImage, QPainter
    scale = 4
    for b in buttons:
        img = QImage(int(vb.width() * scale), int(vb.height() * scale), QImage.Format.Format_ARGB32)
        img.fill(0)
        painter = QPainter(img)
        QSvgRenderer(os.path.join(OUT, b["highlight"])).render(painter)
        painter.end()
        rows = []
        y0, y1 = int(b["box"][1] * scale), int((b["box"][1] + b["box"][3]) * scale)
        for py in range(max(0, y0), min(img.height(), y1), 2 * scale):
            xs = [px for px in range(int(b["box"][0] * scale), min(img.width(), int((b["box"][0] + b["box"][2]) * scale) + 1))
                  if (img.pixel(px, py) >> 24) & 0xFF > 40]
            if len(xs) >= 2:
                rows.append([round(py / scale, 1), round(xs[0] / scale, 1), round(xs[-1] / scale, 1)])
        b["rows"] = rows
    info = {"model": section, "svg": svg_name, "size": [round(vb.width(), 1), round(vb.height(), 1)],
            "source": BASE + svg_name, "license": "Piper, GPL-2.0", "buttons": buttons}
    with open(os.path.join(OUT, svg_name.replace(".svg", ".json")), "w") as f:
        json.dump(info, f, indent=1)
    print(f"{section}: {svg_name}, {len(buttons)} buttons -> {OUT}")
    del app


if __name__ == "__main__":
    main()

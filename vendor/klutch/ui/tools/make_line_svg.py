#!/usr/bin/python3
"""Turn a GameSir Connect cover SVG into Klutch line art: no fills, thin light outlines.

Source art: GameSir Connect's app (its static/devices/<model>/<colour>/Cover.svg). GameSir's artwork: fine in your
own copy of Klutch, don't publish it with the project.
Usage: make_line_svg.py <in.svg> <out.svg> [stroke colour]
"""
import sys
import xml.etree.ElementTree as ET

ET.register_namespace("", "http://www.w3.org/2000/svg")
src, dst = sys.argv[1], sys.argv[2]
colour = sys.argv[3] if len(sys.argv) > 3 else "#dcdcdc"
tree = ET.parse(src)
for el in tree.getroot().iter():
    tag = el.tag.split("}")[1]
    if tag == "style":
        el.text = ""
    if tag in ("path", "circle", "polygon", "rect", "ellipse", "line", "polyline"):
        el.attrib.pop("class", None)
        el.set("style", f"fill:none;stroke:{colour};stroke-width:0.6;stroke-linejoin:round;stroke-linecap:round")
tree.write(dst)

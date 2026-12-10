#!/usr/bin/env python3
"""Turn upstream xpad.c into xpad-g7's xpad_core.c:  apply-g7.py <in xpad.c> <out xpad_core.c>

Replaces the old fixed-context patches/xpad-g7.patch, which broke as soon as upstream added
device-table lines next to ours (happened in 7.4). Each edit is anchored on a stable piece of
xpad.c, must match exactly once, and fails with a message naming the edit otherwise.
"""
import re
import sys

VERSION = "g7-4"
OUR_IDS = [(0x3537, 0x10B7), (0x3537, 0x10B9)]   # keep in sync with src/xpad_g7.h
OUR_NAME = "GameSir G7 Pro 8K"


def fail(what, hint=""):
    sys.exit(f"apply-g7: cannot apply '{what}' - upstream xpad.c changed there.{(' ' + hint) if hint else ''}\n"
             f"Edit apply-g7.py (see the matching step) and rerun ./build.sh.")


def sub_once(src, pattern, repl, what, flags=0):
    new, n = re.subn(pattern, repl, src, count=0, flags=flags)
    if n != 1:
        fail(what, f"({n} matches, expected 1)")
    return new


def device_table(src):
    """Our ids in xpad_device[] with MAP_PADDLES; insert sorted, or upgrade upstream's own entry."""
    start = src.find("} xpad_device[] = {")
    term = src.find("XTYPE_UNKNOWN }", start)
    if start < 0 or term < 0:
        fail("device table", "(xpad_device[] or its terminating entry not found)")
    body_start = src.index("\n", start) + 1
    body_end = src.rfind("\n", 0, term) + 1          # terminator line stays where it is
    lines = src[body_start:body_end].splitlines(keepends=True)
    entry = re.compile(r'^(\s*)\{ 0x([0-9a-fA-F]{4}), 0x([0-9a-fA-F]{4}), ("[^"]*"), ([^,]+), (XTYPE_\w+)(.*)$', re.S)

    for vid, pid in OUR_IDS:
        rows = [(i, m) for i, l in enumerate(lines) if (m := entry.match(l))]
        if not rows:
            fail("device table", "(no entries parsed)")
        key = lambda m: (int(m[2], 16), int(m[3], 16))
        mine = [(i, m) for i, m in rows if key(m) == (vid, pid)]
        if mine:                    # upstream knows the pad now: just make sure paddles are on
            i, m = mine[0]
            if "MAP_PADDLES" not in m[5]:
                mapping = "MAP_PADDLES" if m[5].strip() == "0" else f"{m[5].strip()} | MAP_PADDLES"
                lines[i] = f"{m[1]}{{ 0x{m[2]}, 0x{m[3]}, {m[4]}, {mapping}, {m[6]}{m[7]}"
                print(f"apply-g7: upstream already lists {vid:04x}:{pid:04x} {m[4]} - added MAP_PADDLES")
            continue
        after = next((i for i, m in rows if key(m) > (vid, pid)), rows[-1][0] + 1)
        indent = rows[0][1][1]
        lines.insert(after, f'{indent}{{ 0x{vid:04x}, 0x{pid:04x}, "{OUR_NAME}", MAP_PADDLES, XTYPE_XBOX360 }},\n')
    return src[:body_start] + "".join(lines) + src[body_end:]


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src = open(sys.argv[1]).read()

    src = sub_once(src, r"(#include <linux/module\.h>\n)", r'\1#include "xpad_g7.h"\n', "include")

    src = device_table(src)

    # probe: once xpad's input device exists, hand it to the G7 part
    src = sub_once(src,
        r"(\n(\t+)error = xpad_init_input\(xpad\);\n\t+if \(error\)\n\t+goto err_deinit_output;\n)",
        lambda m: m[1] +
            f"{m[2]}if (xpad_g7_match(le16_to_cpu(udev->descriptor.idVendor),\n"
            f"{m[2]}\t\t  le16_to_cpu(udev->descriptor.idProduct)) &&\n"
            f"{m[2]}    (xpad->mapping & MAP_PADDLES))\n"
            f"{m[2]}\txpad_g7_attach(udev, xpad->dev);\n",
        "probe hook (after xpad_init_input in xpad_probe)")

    # disconnect: detach before xpad tears down its input device
    src = sub_once(src,
        r"(static void xpad_disconnect\(struct usb_interface \*intf\)\n\{\n\tstruct usb_xpad \*xpad = usb_get_intfdata\(intf\);\n)",
        r"\1\n\txpad_g7_detach(xpad->udev);\n",
        "disconnect hook (start of xpad_disconnect)")

    # module init/exit: register the G7 HID driver alongside the usb driver
    src = sub_once(src, r"\nmodule_usb_driver\(xpad_driver\);\n", """
static int __init xpad_init(void)
{
	int error;

	error = xpad_g7_init();
	if (error)
		return error;
	error = usb_register(&xpad_driver);
	if (error)
		xpad_g7_exit();
	return error;
}

static void __exit xpad_exit(void)
{
	usb_deregister(&xpad_driver);
	xpad_g7_exit();
}

module_init(xpad_init);
module_exit(xpad_exit);
""", "module init (module_usb_driver(xpad_driver))")

    src = sub_once(src, r'MODULE_DESCRIPTION\("([^"]*)"\);\n',
        lambda m: f'MODULE_DESCRIPTION("{m[1]} (xpad-g7: + GameSir G7 Pro 8K paddles)");\n'
                  f'MODULE_VERSION("{VERSION}");\n', "MODULE_DESCRIPTION / MODULE_VERSION")

    # upstream must still advertise BTN_GRIP* for MAP_PADDLES, or the extras have no key caps
    if not re.search(r"xpad_btn_paddles\[\] = \{[^}]*BTN_GRIPR[^}]*BTN_GRIPL", src):
        fail("paddle key check", "(xpad_btn_paddles[] no longer maps to BTN_GRIP* - check src/xpad_g7.c codes)")

    open(sys.argv[2], "w").write(src)


if __name__ == "__main__":
    main()

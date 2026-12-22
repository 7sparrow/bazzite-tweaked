// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * xpad-g7: GameSir G7 Pro 8K extra buttons for xpad. See xpad_g7.h.
 *
 * Protocol (from PandaPro8K, confirmed on 3537:10B7 wired and 3537:10B9 dongle):
 *   out report 0x0F, 64 bytes "0F F2 00..": starts the enhanced stream, must
 *   be repeated (~every 500 ms) or the stream stops. Not persistent.
 *   in report 0x12, 64 bytes, ~250/s wired, ~125/s dongle:
 *     byte 60 bit 0x08 rear-left paddle    byte 60 bit 0x10 rear-right paddle
 *     byte 60 bit 0x20 M button
 *     byte 63 bit 0x01 top-left extra      byte 63 bit 0x02 top-right extra
 *
 * The HID interface stays a normal HID device (hidraw, keyboard/mouse/media
 * nodes keep working, so GameSir Connect can still talk to it); we only add
 * the heartbeat and look at report 0x12 in raw_event.
 */
#include <linux/hid.h>
#include <linux/input.h>
#include <linux/module.h>
#include <linux/slab.h>
#include <linux/spinlock.h>
#include <linux/usb.h>
#include <linux/workqueue.h>
#include "xpad_g7.h"

#define G7_HB_REPORT_ID		0x0f
#define G7_HB_LEN		64
#define G7_HB_INTERVAL_MS	500
#define G7_EXT_REPORT_ID	0x12
#define G7_EXT_LEN		64

static bool g7_extras = true;
module_param(g7_extras, bool, 0444);
MODULE_PARM_DESC(g7_extras, "GameSir G7 Pro 8K: report rear paddles/top extras (heartbeat on vendor HID)");

/*
 * The Share button in the middle of the pad has no slot in the Xbox 360 report, so the firmware sends it as a
 * keyboard Print Screen (usage 0x070046) on this HID interface, which made KDE take screenshots. It's mapped to
 * this key instead (default KEY_F14 = 184), to bind freely (Klutch, Steam). 0 = leave it as Print Screen.
 * Only this device's Print Screen changes; real keyboards are untouched.
 */
static unsigned int g7_share_key = KEY_F14;
module_param(g7_share_key, uint, 0444);
MODULE_PARM_DESC(g7_share_key, "GameSir G7 Pro 8K: key code for the Share button (default 184 = F14, 0 = Print Screen)");

struct g7_button {
	u8 byte, mask;
	unsigned int code;
};

/* rear paddles on the "upper" grip codes: those are what SDL calls paddle 1/2 */
static const struct g7_button g7_buttons[] = {
	{ 60, 0x10, BTN_GRIPR  },	/* rear-right paddle */
	{ 60, 0x08, BTN_GRIPL  },	/* rear-left paddle */
	{ 60, 0x20, BTN_TRIGGER_HAPPY1 }, /* M button */
	{ 63, 0x02, BTN_GRIPR2 },	/* top-right extra */
	{ 63, 0x01, BTN_GRIPL2 },	/* top-left extra */
};

/*
 * One pad per USB device. xpad (interface 0) and our HID driver (interface 1)
 * find each other through the shared usb_device. raw_event runs in interrupt
 * context, so this is guarded by a spinlock; xpad detaches before it frees
 * its input device, after which we never touch it.
 */
struct g7_link {
	struct list_head node;
	struct usb_device *udev;
	struct input_dev *input;	/* xpad's, NULL until attached */
	struct hid_device *hdev;	/* ours, NULL until probed */
	u8 last[2];			/* last bytes 60/63 seen, to report changes */
};

static LIST_HEAD(g7_links);
static DEFINE_SPINLOCK(g7_lock);

struct g7_hid {
	struct hid_device *hdev;
	struct usb_device *udev;
	struct delayed_work heartbeat;
	u8 *hb_buf;
};

static struct g7_link *g7_find(struct usb_device *udev)
{
	struct g7_link *l;

	list_for_each_entry(l, &g7_links, node)
		if (l->udev == udev)
			return l;
	return NULL;
}

/* lock held; adds a link if there isn't one (GFP_ATOMIC, may return NULL) */
static struct g7_link *g7_get(struct usb_device *udev)
{
	struct g7_link *l = g7_find(udev);

	if (!l) {
		l = kzalloc(sizeof(*l), GFP_ATOMIC);
		if (!l)
			return NULL;
		l->udev = udev;
		list_add(&l->node, &g7_links);
	}
	return l;
}

/* lock held: release any held extras so nothing stays stuck */
static void g7_release_all(struct g7_link *l)
{
	int i;

	if (l->input && (l->last[0] || l->last[1])) {
		for (i = 0; i < ARRAY_SIZE(g7_buttons); i++)
			input_report_key(l->input, g7_buttons[i].code, 0);
		input_sync(l->input);
	}
	l->last[0] = l->last[1] = 0;
}

static void g7_put_if_unused(struct g7_link *l)
{
	if (!l->input && !l->hdev) {
		list_del(&l->node);
		kfree(l);
	}
}

void xpad_g7_attach(struct usb_device *udev, struct input_dev *dev)
{
	struct g7_link *l;
	unsigned long flags;

	if (!g7_extras)
		return;
	/* M is an additional independent button in vendor report 0x12. */
	input_set_capability(dev, EV_KEY, BTN_TRIGGER_HAPPY1);

	spin_lock_irqsave(&g7_lock, flags);
	l = g7_get(udev);
	if (l)
		l->input = dev;
	spin_unlock_irqrestore(&g7_lock, flags);
}

void xpad_g7_detach(struct usb_device *udev)
{
	struct g7_link *l;
	unsigned long flags;

	spin_lock_irqsave(&g7_lock, flags);
	l = g7_find(udev);
	if (l) {
		g7_release_all(l);
		l->input = NULL;
		g7_put_if_unused(l);
	}
	spin_unlock_irqrestore(&g7_lock, flags);
}

static void g7_heartbeat_work(struct work_struct *work)
{
	struct g7_hid *g = container_of(to_delayed_work(work), struct g7_hid, heartbeat);
	int ret;

	memset(g->hb_buf, 0, G7_HB_LEN);
	g->hb_buf[0] = G7_HB_REPORT_ID;
	g->hb_buf[1] = 0xf2;
	ret = hid_hw_output_report(g->hdev, g->hb_buf, G7_HB_LEN);
	if (ret < 0)
		hid_dbg(g->hdev, "g7 heartbeat failed: %d\n", ret);
	schedule_delayed_work(&g->heartbeat, msecs_to_jiffies(G7_HB_INTERVAL_MS));
}

static int g7_raw_event(struct hid_device *hdev, struct hid_report *report,
			u8 *data, int size)
{
	struct g7_hid *g = hid_get_drvdata(hdev);
	struct g7_link *l;
	unsigned long flags;
	u8 now[2];
	int i;

	if (!g || size < G7_EXT_LEN || data[0] != G7_EXT_REPORT_ID)
		return 0;

	now[0] = data[60];
	now[1] = data[63];

	spin_lock_irqsave(&g7_lock, flags);
	l = g7_find(g->udev);
	if (l && l->input && (now[0] != l->last[0] || now[1] != l->last[1])) {
		for (i = 0; i < ARRAY_SIZE(g7_buttons); i++) {
			const struct g7_button *b = &g7_buttons[i];

			input_report_key(l->input, b->code,
					 data[b->byte] & b->mask);
		}
		input_sync(l->input);
		l->last[0] = now[0];
		l->last[1] = now[1];
	}
	spin_unlock_irqrestore(&g7_lock, flags);

	return 0;	/* let hidraw and everyone else see it too */
}

/* Share button: Print Screen on this interface -> g7_share_key (see above). */
static int g7_input_mapping(struct hid_device *hdev, struct hid_input *hi,
			    struct hid_field *field, struct hid_usage *usage,
			    unsigned long **bit, int *max)
{
	if (g7_share_key && g7_share_key <= KEY_MAX &&
	    usage->hid == (HID_UP_KEYBOARD | 0x46)) {
		hid_map_usage_clear(hi, usage, bit, max, EV_KEY, g7_share_key);
		return 1;
	}
	return 0;	/* everything else: the default mapping */
}

static int g7_probe(struct hid_device *hdev, const struct hid_device_id *id)
{
	struct usb_interface *intf;
	struct g7_link *l;
	struct g7_hid *g;
	unsigned long flags;
	int ret;

	/* like hid-generic: separate kbd / mouse / consumer input nodes */
	hdev->quirks |= HID_QUIRK_INPUT_PER_APP;

	ret = hid_parse(hdev);
	if (ret)
		return ret;
	ret = hid_hw_start(hdev, HID_CONNECT_DEFAULT);
	if (ret)
		return ret;

	/* only the interface carrying the 0x12 vendor report, and only if wanted */
	if (!g7_extras || !hid_is_usb(hdev) ||
	    !hdev->report_enum[HID_INPUT_REPORT].report_id_hash[G7_EXT_REPORT_ID] ||
	    !hdev->report_enum[HID_OUTPUT_REPORT].report_id_hash[G7_HB_REPORT_ID])
		return 0;

	g = devm_kzalloc(&hdev->dev, sizeof(*g), GFP_KERNEL);
	if (!g)
		goto plain;
	g->hb_buf = devm_kzalloc(&hdev->dev, G7_HB_LEN, GFP_KERNEL);
	if (!g->hb_buf)
		goto plain;
	intf = to_usb_interface(hdev->dev.parent);
	g->hdev = hdev;
	g->udev = interface_to_usbdev(intf);
	INIT_DELAYED_WORK(&g->heartbeat, g7_heartbeat_work);

	spin_lock_irqsave(&g7_lock, flags);
	l = g7_get(g->udev);
	if (l)
		l->hdev = hdev;
	spin_unlock_irqrestore(&g7_lock, flags);
	if (!l)
		goto plain;

	/* keep the interrupt-in pipe running even with no hidraw reader */
	ret = hid_hw_open(hdev);
	if (ret) {
		hid_warn(hdev, "g7: hid_hw_open failed (%d), extras disabled\n", ret);
		spin_lock_irqsave(&g7_lock, flags);
		l->hdev = NULL;
		g7_put_if_unused(l);
		spin_unlock_irqrestore(&g7_lock, flags);
		goto plain;
	}

	hid_set_drvdata(hdev, g);
	schedule_delayed_work(&g->heartbeat, 0);
	hid_info(hdev, "xpad-g7: G7 Pro 8K extras enabled (M/paddles/top buttons -> BTN_TRIGGER_HAPPY1/BTN_GRIP*)\n");
	return 0;

plain:
	return 0;	/* still a working plain HID device */
}

static void g7_remove(struct hid_device *hdev)
{
	struct g7_hid *g = hid_get_drvdata(hdev);
	struct g7_link *l;
	unsigned long flags;

	if (g) {
		cancel_delayed_work_sync(&g->heartbeat);
		hid_set_drvdata(hdev, NULL);
		spin_lock_irqsave(&g7_lock, flags);
		l = g7_find(g->udev);
		if (l) {
			g7_release_all(l);
			l->hdev = NULL;
			g7_put_if_unused(l);
		}
		spin_unlock_irqrestore(&g7_lock, flags);
		hid_hw_close(hdev);
	}
	hid_hw_stop(hdev);
}

static const struct hid_device_id g7_hid_ids[] = {
	{ HID_USB_DEVICE(XPAD_G7_VID, XPAD_G7_PID_WIRED) },
	{ HID_USB_DEVICE(XPAD_G7_VID, XPAD_G7_PID_DONGLE) },
	{ }
};
MODULE_DEVICE_TABLE(hid, g7_hid_ids);

static struct hid_driver g7_hid_driver = {
	.name		= "xpad-g7",
	.id_table	= g7_hid_ids,
	.probe		= g7_probe,
	.remove		= g7_remove,
	.raw_event	= g7_raw_event,
	.input_mapping	= g7_input_mapping,
};

int xpad_g7_init(void)
{
	return hid_register_driver(&g7_hid_driver);
}

void xpad_g7_exit(void)
{
	hid_unregister_driver(&g7_hid_driver);
}

/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * xpad-g7: GameSir G7 Pro 8K extra buttons for xpad.
 *
 * The pad's XInput interface (handled by xpad) has no bits for the two rear
 * paddles and two top extras. They are only reported on the pad's vendor HID
 * interface (report 0x12), and only while a 0F F2 heartbeat is being sent.
 * This part binds that HID interface, keeps the heartbeat going, and reports
 * the four buttons on xpad's input device as BTN_GRIP*.
 */
#ifndef XPAD_G7_H
#define XPAD_G7_H

#include <linux/types.h>

struct usb_device;
struct input_dev;

#define XPAD_G7_VID		0x3537
#define XPAD_G7_PID_WIRED	0x10b7	/* USB cable, XInput mode */
#define XPAD_G7_PID_DONGLE	0x10b9	/* 2.4 GHz dongle with the pad connected */

static inline bool xpad_g7_match(u16 vid, u16 pid)
{
	return vid == XPAD_G7_VID &&
	       (pid == XPAD_G7_PID_WIRED || pid == XPAD_G7_PID_DONGLE);
}

int xpad_g7_init(void);
void xpad_g7_exit(void);

/* called by xpad once its input device exists / before it goes away */
void xpad_g7_attach(struct usb_device *udev, struct input_dev *dev);
void xpad_g7_detach(struct usb_device *udev);

#endif

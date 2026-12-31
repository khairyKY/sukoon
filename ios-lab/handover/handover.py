"""Shows a sensor's hand-over code on this laptop's screen, for the iPhone test app to scan.

    python ios-lab/handover/handover.py D:\\path\\to\\backup.zip

Reads only the sensor's own values out of a Sukoon backup. They are never printed, saved or sent: the
code is drawn in a window that closes by itself. The backup also holds an account and health data, so
delete it from the laptop and the phone afterwards.

For a practice with the fake sensor, type `code` in fake_sensor.py instead.
"""
import base64
import json
import sys
import time
import xml.etree.ElementTree as ET
import zipfile

PREFS = 'shared_prefs/sukoon_prefs.xml'
WANTED = {'libre_uid', 'libre_patch_info', 'libre_fram', 'libre_start_millis', 'libre_unlock_count', 'libre_ble_address'}
FRESH_SECONDS, SHOWN_SECONDS = 10 * 60, 90


class Stop(Exception):
    pass


def payload(kind, uid, patch, fram, start_millis, count, mac, at):
    return json.dumps({
        'v': 1, 'kind': kind, 'uid': uid.lower(), 'patch': patch.lower(),
        'fram': base64.b64encode(bytes.fromhex(fram)).decode(),
        'start': int(start_millis), 'count': int(count), 'mac': mac, 'at': int(at),
    }, separators=(',', ':'))


def from_backup(path, now):
    try:
        with zipfile.ZipFile(path) as z:
            made = time.mktime(max(i.date_time for i in z.infolist()) + (0, 0, -1))
            found = {e.get('name'): e.get('value', e.text) for e in ET.fromstring(z.read(PREFS)) if e.get('name') in WANTED}
    except (OSError, KeyError, ValueError, zipfile.BadZipFile, ET.ParseError):
        raise Stop('That is not a Sukoon backup.') from None  # never the file's own text
    if missing := WANTED - found.keys():
        raise Stop(f'No sensor in this backup ({len(missing)} values missing).')
    if not -120 <= now - made <= FRESH_SECONDS:
        raise Stop('This backup is more than 10 minutes old, so its login number may be used up. Give the sensor back to the Android phone.')
    return payload('real', found['libre_uid'], found['libre_patch_info'], found['libre_fram'],
                   found['libre_start_millis'], found['libre_unlock_count'], found['libre_ble_address'], made)


def show(text):
    import tkinter as tk

    import cv2
    code = cv2.QRCodeEncoder_create().encode(text)
    code = cv2.resize(code, None, fx=8, fy=8, interpolation=cv2.INTER_NEAREST)
    code = cv2.copyMakeBorder(code, 40, 40, 40, 40, cv2.BORDER_CONSTANT, value=255)
    window = tk.Tk()
    window.title('Scan with the iPhone')
    window.attributes('-topmost', True)
    image = tk.PhotoImage(data=cv2.imencode('.png', code)[1].tobytes())
    tk.Label(window, image=image).pack()
    window.after(SHOWN_SECONDS * 1000, window.destroy)
    window.mainloop()


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    try:
        show(sys.stdin.read() if sys.argv[1] == '-' else from_backup(sys.argv[1], time.time()))
    except Stop as why:
        sys.exit(str(why))

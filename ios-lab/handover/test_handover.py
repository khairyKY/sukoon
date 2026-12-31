"""python ios-lab/handover/test_handover.py   Made-up values only."""
import base64
import json
import sys
import tempfile
import time
import zipfile
from pathlib import Path

import handover as h

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'fake'))
import sensor as s  # noqa: E402

XML = f'''<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<map><string name="ai_key">SECRET</string><string name="libre_uid">{s.UID.hex()}</string>
<string name="libre_patch_info">{s.PATCH.hex()}</string><string name="libre_fram">{s.memory().hex()}</string>
<long name="libre_start_millis" value="1790000000000" /><int name="libre_unlock_count" value="41" />
<string name="libre_ble_address">AA:BB:CC:DD:EE:FF</string></map>'''


def backup(path, xml, made):
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr(zipfile.ZipInfo(h.PREFS, time.localtime(made)[:6]), xml)


def refused(path):
    try:
        h.from_backup(path, now)
    except h.Stop as why:
        assert 'SECRET' not in str(why) and s.UID.hex() not in str(why)
        return True


now = time.time()
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder) / 'b.zip'
    backup(path, XML, now - 60)
    text = h.from_backup(path, now)
    got = json.loads(text)
    assert 'SECRET' not in text
    assert (got['kind'], got['count'], got['start'], got['mac']) == ('real', 41, 1790000000000, 'AA:BB:CC:DD:EE:FF')
    assert got['uid'] == s.UID.hex() and base64.b64decode(got['fram']) == s.memory()
    assert abs(got['at'] - (now - 60)) <= 2
    backup(path, XML, now - 11 * 60)
    assert refused(path)  # old: the login number may be used up
    backup(path, XML.replace('libre_unlock_count', 'other'), now)
    assert refused(path)
    backup(path, XML[:-9], now)
    assert refused(path)
    path.write_bytes(b'SECRET')
    assert refused(path)
try:
    import cv2
except ImportError:
    print('ok (no cv2 here: the picture itself not checked)')
else:
    code = cv2.copyMakeBorder(cv2.resize(cv2.QRCodeEncoder_create().encode(text), None, fx=8, fy=8, interpolation=cv2.INTER_NEAREST), 40, 40, 40, 40, cv2.BORDER_CONSTANT, value=255)
    assert cv2.QRCodeDetector().detectAndDecode(code)[0] == text
    print('ok, and the code reads back')

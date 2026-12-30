"""The pretend Libre 2 itself: its identity, memory, login check and packets. No Bluetooth in here.

Everything is made up. The cipher comes from tools/libre2_reference.py, which was written separately
from the Swift and Kotlin versions, so the three check each other.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import libre2_reference as ref  # noqa: E402

UID = bytes.fromhex('0E02AD49FE9307E0')
PATCH = bytes.fromhex('7F0E310136C6')
CODE = 42
I2, I3, I4, I6 = 500, 20, 9000, 6000
TEMPERATURE = 6500
LIFETIME = 15 * 1440 + 60
TREND = [0, 2, 4, 6, 7, 12, 15]


def tables():
    text = (ROOT / 'app/src/main/java/com/sukoon/app/data/source/libre/FactoryCalibrationTables.kt').read_text(encoding='utf-8')
    return [[float(v) for v in re.findall(r'-?\d+\.\d+|-?\d+', re.search(name + r' = doubleArrayOf\((.*?)\n\)', text, re.S)[1])]
            for name in ('CALIBRATION_T1', 'CALIBRATION_T2')]


T1, T2 = tables()


def mg_dl(raw):
    return ref.calibrate(T1, T2, I2, I3, I4, I6, raw, TEMPERATURE, 0)


RAW = {}
for _raw in range(1, 1 << 14):
    _v = mg_dl(_raw)
    if 20 <= _v <= 500:
        RAW.setdefault(_v, _raw)


def put_bits(buf, byte, bit, count, value):
    assert 0 <= value < 1 << count
    for i in range(count):
        at = byte * 8 + bit + i
        buf[at // 8] = buf[at // 8] & ~(1 << at % 8) | (value >> i & 1) << at % 8


def seal(buf, start, end, at):
    crc = ref.crc16(buf[start:end])
    buf[at], buf[at + 1] = crc >> 8, crc & 0xFF


def memory(age=1500):
    """The decrypted memory a hand-over would carry: only the parts the app reads are filled in."""
    fram = bytearray(344)
    fram[4] = 3  # running
    put_bits(fram, 2, 3, 10, I2)
    put_bits(fram, 0x150, 0, 8, I3)
    put_bits(fram, 0x150, 8, 14, I4)
    put_bits(fram, 0x150, 0x34, 12, I6 >> 2)
    fram[316:318] = age.to_bytes(2, 'little')
    fram[326:328] = LIFETIME.to_bytes(2, 'little')
    for start, end, at in ((2, 24, 0), (26, 320, 24), (322, 344, 320)):
        seal(fram, start, end, at)
    return bytes(fram)


def packet(age, glucose_at, head=b'\x12\x34'):
    """One 46-byte packet. glucose_at(minute) gives mg/dL, or None for an error record."""
    plain = bytearray(44)
    minutes = [age - t for t in TREND] + [(age - 2) // 15 * 15 - 15 * i for i in range(3)]
    for i, minute in enumerate(minutes):
        value = glucose_at(minute) if minute >= 0 else None
        if value is not None:
            put_bits(plain, i * 4, 0, 14, RAW[value])
            put_bits(plain, i * 4, 14, 12, TEMPERATURE >> 2)
    plain[40:42] = age.to_bytes(2, 'little')
    seal(plain, 0, 42, 42)
    key = ref.ble_key(UID, head)
    return head + bytes(p ^ k for p, k in zip(plain, key))


def chunks(data):
    return data[:20], data[20:38], data[38:]


class Login:
    """Takes only the right 12 bytes with a counter higher than the last one."""

    def __init__(self):
        self.last = 0

    def check(self, data):
        if len(data) != 12:
            return False, 'wrong length'
        count = int.from_bytes(data[:4], 'little') - CODE
        if count <= 0 or bytes(ref.unlock_payload(UID, PATCH, CODE, count)) != data:
            return False, 'wrong keys'
        if count <= self.last:
            return False, f'counter {count} is not above {self.last}'
        self.last = count
        return True, f'counter {count}'

"""python ios-lab/fake/test_sensor.py"""
import sensor as s

# The same numbers the Android app's Libre2Test.kt expects.
UID, OLD = bytes.fromhex('0E02AD49FE9307E0'), bytes.fromhex('9D08300136C6')
assert bytes(s.ref.unlock_payload(UID, OLD, 42, 300)).hex().upper() == '560100001893CEC23C0D03D7'
assert s.ref.calibrate(s.T1, s.T2, 500, 20.0, 9000.0, 6000.0, 1800, 6500, 0) == 181
assert len(s.T1) == len(s.T2) >= 1000

# Every number the lab may send exists, and a packet decodes back to what went in.
assert all(v in s.RAW for v in range(40, 401))
data = s.packet(1500, lambda m: 48 if m > 1495 else 110)
assert [len(c) for c in s.chunks(data)] == [20, 18, 8] and b''.join(s.chunks(data)) == data
plain = [d ^ k for d, k in zip(data[2:], s.ref.ble_key(s.UID, data[:2]))]
assert s.ref.crc16(plain[:42]) == plain[42] << 8 | plain[43]
assert plain[40] | plain[41] << 8 == 1500
values = [s.mg_dl(s.ref.read_bits(plain, i * 4, 0, 14)) for i in range(10)]
assert values == [48, 48, 48, 110, 110, 110, 110, 110, 110, 110], values
assert all(s.ref.read_bits(plain, i * 4, 14, 12) << 2 == s.TEMPERATURE for i in range(10))

fram = s.memory()
assert all(s.ref.crc16(fram[a:b]) == fram[at] << 8 | fram[at + 1] for a, b, at in ((2, 24, 0), (26, 320, 24), (322, 344, 320)))
assert s.ref.read_bits(fram, 2, 3, 10) == s.I2 and s.ref.read_bits(fram, 0x150, 0x34, 12) << 2 == s.I6
assert s.ref.read_bits(fram, 0x150, 8, 14) == s.I4 and s.ref.read_bits(fram, 0x150, 0, 8) == s.I3

# The login check: right keys, counter always up.
login = s.Login()
pay = lambda c: bytes(s.ref.unlock_payload(s.UID, s.PATCH, 42, c))
assert login.check(pay(1))[0] and login.check(pay(5))[0]
assert not login.check(pay(5))[0] and not login.check(pay(4))[0]
wrong = bytearray(pay(6)); wrong[11] ^= 1
assert not login.check(bytes(wrong))[0] and not login.check(b'')[0]
assert login.check(pay(6))[0]
print('ok')

# The lab run: silent until logged in, lows where planned, and scoring that never hides a miss.
import io, random
import fake_sensor as f
from score import score

plan = f.night_plan(20, random.Random(1))
assert len(plan) == 20 and all(b - a >= 16 for a, b in zip(plan, plan[1:]))
lab = f.Lab(io.StringIO(), [3])
assert lab.minute() is None                      # nobody there
lab.radio('SUBSCRIBERS 1'); assert lab.minute() is None  # listening, not logged in
lab.radio('LOGIN ' + pay(1).hex()); assert len(lab.minute()) == 46 and lab.line[1503] == 50
lab.command('quiet'); assert lab.minute() is None
lab.command('talk'); lab.radio('SUBSCRIBERS 0'); assert lab.minute() is None and not lab.logged_in
laptop = [{'t': t * 60, 'event': 'packet', 'mgdl': v} for t, v in enumerate([110, 50, 50, 110, 110, 50, 110, 50, 110, 110])]
phone = [{'t': 65, 'event': 'sound running', 'alarm': 'urgentLow'}, {'t': 560, 'event': 'sound running', 'alarm': 'urgentLow'},
         {'t': 301, 'event': 'sound running', 'alarm': 'signalLoss'}]
assert score(laptop, phone) == [(60, 5), (300, None), (420, 140)]
print('ok, lab run')

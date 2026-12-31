"""Writes the Swift files that are copied or computed, not typed. Run after changing sensor.py:
    python ios-lab/fake/make_swift.py
"""
from pathlib import Path

import sensor as s

LAB = Path(__file__).resolve().parents[1]


def table(name, values):
    rows = [', '.join(map(repr, values[i:i + 8])) for i in range(0, len(values), 8)]
    return f'let {name}: [Double] = [\n' + ''.join(f'    {r},\n' for r in rows) + ']\n'


def write(path, text):
    (LAB / path).write_text('// Made by ios-lab/fake/make_swift.py. Do not edit by hand.\n' + text, encoding='utf-8', newline='\n')


write('Core/CalibrationTables.swift',
      "// Factory calibration tables from GlucoseDirect (MIT, (c) 2023 Reimar Metzen); see THIRD_PARTY_NOTICES.md.\n\n"
      + table('calibrationT1', s.T1) + '\n' + table('calibrationT2', s.T2))

write('Core/FakeSensor.swift', f'''
/// The made-up sensor the laptop plays. Not a real sensor's values.
public enum FakeSensor {{
    public static let uid = "{s.UID.hex()}"
    public static let patchInfo = "{s.PATCH.hex()}"
    public static let memory = "{s.memory().hex()}"
}}
''')

line = {m: 100 + (m % 40) for m in range(1400, 1600)}
line.update({1500: 48, 1498: None})
bad = bytes(s.packet(1500, line.get))
# 1485 is in there twice, as recent and as history: real packets do that every 15 minutes.
read = sorted((m, line[m]) for m in [1500 - t for t in s.TREND] + [1485, 1470, 1455] if line[m] is not None)
logins = ',\n'.join(f'        ({c}, "{bytes(s.ref.unlock_payload(s.UID, s.PATCH, s.CODE, c)).hex()}")' for c in (1, 2, 300, 70000))
write('Tests/Vectors.swift', f'''
enum Vectors {{
    static let packet = "{bad.hex()}"
    static let age = 1500
    static let points: [(minute: Int, mgDl: Int)] = {[tuple(p) for p in read]}
    static let logins: [(count: UInt32, payload: String)] = [
{logins},
    ]
}}
''')
print('readings in the test packet:', read)

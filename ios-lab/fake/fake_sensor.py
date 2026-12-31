"""A pretend Libre 2 on this laptop, for testing the iPhone lab app. Windows 10/11, nothing to install.

    python ios-lab/fake/fake_sensor.py                 steady at 110; type commands
    python ios-lab/fake/fake_sensor.py --night 20      20 lows spread at random, then steady

Commands: a number (glucose from now on), low (4 minutes at 50, then 110), quiet (stop sending),
talk (send again), code (the practice hand-over code, for the app's Sensor test), quit. Every event goes to a log file, for score.py.
"""
import argparse
import json
import queue
import random
import subprocess
import sys
import threading
import time
from pathlib import Path

import sensor as s

HERE = Path(__file__).resolve().parent
NET = Path(r'C:\Windows\Microsoft.NET')
STEADY, LOW, LOW_MINUTES = 110, 50, 4


def build_radio():
    exe = HERE / 'build' / 'radio.exe'
    source = HERE / 'Radio.cs'
    if exe.exists() and exe.stat().st_mtime > source.stat().st_mtime:
        return exe
    exe.parent.mkdir(exist_ok=True)
    gac = NET / 'assembly/GAC_MSIL'
    names = ['System.Runtime', 'System.Runtime.InteropServices.WindowsRuntime', 'System.Threading.Tasks']
    refs = [next((gac / n).rglob('*.dll')) for n in names] + sorted(Path(r'C:\Windows\System32\WinMetadata').glob('*.winmd'))
    subprocess.run([NET / 'Framework64/v4.0.30319/csc.exe', '/nologo', f'/out:{exe}', *[f'/r:{r}' for r in refs], source], check=True)
    return exe


def night_plan(count, rng):
    """Minutes (from the start) at which each low begins: far enough apart for the alarm to clear."""
    at, plan = 10, []
    for _ in range(count):
        at += rng.randint(16, 26)
        plan.append(at)
    return plan


class Lab:
    def __init__(self, log, plan):
        self.log_file, self.lows = log, set(plan)
        self.login, self.logged_in, self.subscribers = s.Login(), False, 0
        self.level, self.low_left, self.quiet = STEADY, 0, False
        self.first = self.age = 1500
        self.line = {}

    def log(self, event, **more):
        entry = {'t': round(time.time(), 3), 'event': event, **more}
        self.log_file.write(json.dumps(entry) + '\n')
        self.log_file.flush()
        print(time.strftime('%H:%M:%S'), event, *[f'{k}={v}' for k, v in more.items()], flush=True)

    def radio(self, line):
        kind, _, rest = line.partition(' ')
        if kind == 'LOGIN':
            self.logged_in, why = self.login.check(bytes.fromhex(rest))
            self.log('login', ok=self.logged_in, why=why)
        elif kind == 'SUBSCRIBERS':
            self.subscribers = int(rest)
            if not self.subscribers:
                self.logged_in = False
            self.log('subscribers', n=self.subscribers)
        elif kind == 'SENT':
            if rest != 'Success':
                self.log('not delivered', why=rest)
        else:
            self.log(kind.lower(), why=rest)

    def code(self):
        """The practice hand-over: the same code a real one uses, with this made-up sensor's values."""
        sys.path.insert(0, str(HERE.parent / 'handover'))
        import handover
        now = time.time()
        return handover.payload('fake', s.UID.hex(), s.PATCH.hex(), s.memory().hex(), (now - self.age * 60) * 1000, self.login.last, '', now)

    def command(self, text):
        if text == 'code':
            # A window of its own, so the sensor keeps its minutes.
            window = subprocess.Popen([sys.executable, HERE.parent / 'handover/handover.py', '-'], stdin=subprocess.PIPE, text=True)
            window.stdin.write(self.code())
            window.stdin.close()
            return self.log('code shown', age=self.age)
        if text == 'low':
            self.low_left = LOW_MINUTES
        elif text in ('quiet', 'talk'):
            self.quiet = text == 'quiet'
        elif text.isdigit() and int(text) in s.RAW:
            self.level, self.low_left = int(text), 0
        else:
            print('low, quiet, talk, code, quit, or a glucose from 20 to 500')
            return
        self.log('command', text=text)

    def minute(self):
        """One sensor minute. Returns the packet to send, or None when a real sensor would stay silent."""
        self.age += 1
        if self.age - self.first in self.lows:
            self.low_left = LOW_MINUTES
        value = LOW if self.low_left else self.level
        self.low_left = max(0, self.low_left - 1)
        self.line[self.age] = value
        heard = self.logged_in and self.subscribers and not self.quiet
        self.log('packet' if heard else 'no packet', age=self.age, mgdl=value)
        return s.packet(self.age, lambda m: self.line.get(m, STEADY), random.randbytes(2)) if heard else None


def main():
    args = argparse.ArgumentParser()
    args.add_argument('--night', type=int, default=0, metavar='LOWS')
    args.add_argument('--minute', type=float, default=60, help='seconds in a sensor minute (shorter only to test this script)')
    args = args.parse_args()
    plan = night_plan(args.night, random.Random())
    if plan:
        print(f'{len(plan)} lows over {plan[-1] / 60:.1f} hours')
    logs = HERE / 'logs'
    logs.mkdir(exist_ok=True)
    radio = subprocess.Popen([build_radio()], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    events = queue.Queue()

    def pump(stream, kind):
        for line in stream:
            events.put((kind, line.strip()))
        events.put((kind, None))

    threading.Thread(target=pump, args=(radio.stdout, 'radio'), daemon=True).start()
    threading.Thread(target=pump, args=(sys.stdin, 'typed'), daemon=True).start()
    with open(logs / time.strftime('laptop-%Y%m%d-%H%M%S.jsonl'), 'w', encoding='utf-8') as file:
        lab = Lab(file, plan)
        lab.log('start', lows=len(plan))
        due = time.monotonic() + args.minute
        try:
            while True:
                try:
                    kind, line = events.get(timeout=max(0, due - time.monotonic()))
                except queue.Empty:
                    due += args.minute
                    data = lab.minute()
                    for chunk in s.chunks(data) if data else ():
                        radio.stdin.write(chunk.hex() + '\n')
                    radio.stdin.flush()
                    continue
                if kind == 'radio' and line is None:
                    lab.log('radio stopped')
                    return 1
                if kind == 'radio':
                    lab.radio(line)
                elif line == 'quit':
                    return 0
                elif line:
                    lab.command(line)
        except KeyboardInterrupt:
            return 0
        finally:
            lab.log('end')
            radio.stdin.close()
            try:
                radio.wait(5)
            except subprocess.TimeoutExpired:
                radio.kill()


if __name__ == '__main__':
    sys.exit(main())

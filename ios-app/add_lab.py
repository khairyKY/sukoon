"""Puts the test section (ios-lab/) into the app Capacitor generated. Run in ios-app/ after setup.sh.

The Swift files join the app's own target, so there is one app and one app ID. No new entitlements.
"""
import plistlib
import re
from pathlib import Path

LAB, APP = Path('../ios-lab'), Path('ios/App/App')


def swap(path, *pairs):
    text = path.read_text(encoding='utf-8')
    for old, new in pairs:
        assert text.count(old) == 1, f'the Capacitor template changed: {old!r} in {path.name}'
        text = text.replace(old, new)
    path.write_text(text, encoding='utf-8')


names = []
(APP / 'Lab').mkdir()
for source in sorted([*LAB.glob('Core/*.swift'), *LAB.glob('App/*.swift')]):
    text = source.read_text(encoding='utf-8')
    (APP / 'Lab' / source.name).write_text(re.sub(r'^import SukoonCore\n|\bSukoonCore\.', '', text, flags=re.M), encoding='utf-8')
    names.append(source.name)
assert len(names) == len(set(names)) > 10

# The project: each file next to AppDelegate.swift, in the same three places plus its build entry.
project = Path('ios/App/App.xcodeproj/project.pbxproj')
text = project.read_text(encoding='utf-8')
rows = {'build': '', 'file': '', 'group': '', 'sources': ''}
for i, name in enumerate(names):
    ref, build = f'5AB0{i:020X}', f'5AB1{i:020X}'
    rows['build'] += f'\t\t{build} /* {name} in Sources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};\n'
    rows['file'] += f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "Lab/{name}"; sourceTree = "<group>"; }};\n'
    rows['group'] += f'\t\t\t\t{ref} /* {name} */,\n'
    rows['sources'] += f'\t\t\t\t{build} /* {name} in Sources */,\n'
for pattern, key in ((r'^\t\t\w+ /\* AppDelegate\.swift in Sources \*/ = .*\n', 'build'), (r'^\t\t\w+ /\* AppDelegate\.swift \*/ = .*\n', 'file'),
                     (r'^\t+\w+ /\* AppDelegate\.swift \*/,\n', 'group'), (r'^\t+\w+ /\* AppDelegate\.swift in Sources \*/,\n', 'sources')):
    text, n = re.subn(pattern, lambda m: m[0] + rows[key], text, flags=re.M)
    assert n == 1, f'the Capacitor template changed: {key}'
text, n = re.subn(r'IPHONEOS_DEPLOYMENT_TARGET = [\d.]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 26.1;', text)  # AlarmKit's buttons
assert n >= 2
project.write_text(text, encoding='utf-8')

swap(APP / 'AppDelegate.swift', ('        // Override point for customization after application launch.\n', '        LabDoor.wake()\n'))
swap(APP / 'SceneDelegate.swift',
     ('        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)\n    }\n',
      '        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)\n'
      '        LabDoor.open(connectionOptions.shortcutItem, over: window)\n    }\n\n'
      '    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {\n'
      '        LabDoor.open(shortcutItem, over: window)\n        completionHandler(true)\n    }\n'))

info = APP / 'Info.plist'
plist = plistlib.loads(info.read_bytes())
plist.update({
    'UIBackgroundModes': ['bluetooth-central', 'audio'],
    'UIFileSharingEnabled': True,
    'LSSupportsOpeningDocumentsInPlace': True,
    'NSBluetoothAlwaysUsageDescription': 'Connects to the fake sensor on your laptop, or to your own sensor in a supervised test.',
    'NSCameraUsageDescription': "Scans the hand-over code on your laptop's screen.",
    'NSAlarmKitUsageDescription': 'Tests whether alarms ring with the phone locked.',
    'UIApplicationShortcutItems': [{
        'UIApplicationShortcutItemType': 'com.sukoon.app.testing',
        'UIApplicationShortcutItemTitle': 'For testing',
        'UIApplicationShortcutItemIconSymbolName': 'wrench.and.screwdriver',
    }],
})
info.write_bytes(plistlib.dumps(plist))
print(len(names), 'files added')

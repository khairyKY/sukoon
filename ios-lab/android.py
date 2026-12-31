#!/usr/bin/env python3
"""Android's own words, icons and alarm sounds, made ready for the iPhone app, so nothing is typed twice.
Writes build/words-<language>.json, build/Icons.xcassets and build/Sounds. Stops if the app asks for a word or icon Android doesn't have."""
import html, json, pathlib, re, shutil, sys

here = pathlib.Path(__file__).parent
res = here.parent / "app/src/main/res"
out = here / "build"
out.mkdir(exist_ok=True)


def clean(s):
    s = re.sub(r"<!\[CDATA\[(.*?)\]\]>", r"\1", s, flags=re.S)
    s = re.sub(r"</?(b|i|u|xliff:g)\b[^>]*>", "", s)
    s = re.sub(r"\s+", " ", html.unescape(s)).strip()
    if len(s) > 1 and s[0] == s[-1] == '"': s = s[1:-1]
    s = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m[1], 16)), s)
    return re.sub(r" ?\\n ?", "\n", s).replace("\\'", "'").replace('\\"', '"').replace("\\@", "@").replace("\\?", "?")


def load(folder):
    words = {}
    for file in sorted((res / folder).glob("*.xml")):
        text = re.sub(r"<!--.*?-->", "", file.read_text(encoding="utf-8"), flags=re.S)
        words.update({k: clean(v) for k, v in re.findall(r'<string name="([^"]+)"[^>]*>(.*?)</string>', text, re.S)})
        for k, body in re.findall(r'<plurals name="([^"]+)"[^>]*>(.*?)</plurals>', text, re.S):
            words[k] = {q: clean(v) for q, v in re.findall(r'<item quantity="(\w+)">(.*?)</item>', body, re.S)}
    return words


english, standard = load("values"), load("values-ar")
# iPhone wording that must differ from Android's: only where the phone itself is different.
own = json.loads((here / "words.json").read_text(encoding="utf-8"))
languages = {"en": {**english, **{k: v[0] for k, v in own.items()}},
             "ar": {**english, **standard, **load("values-ar-rEG"), **{k: v[1] for k, v in own.items()}},
             "ar-001": {**english, **standard, **{k: v[2] if len(v) > 2 else v[1] for k, v in own.items()}}}
for name, words in languages.items():
    text = json.dumps(words, ensure_ascii=False, sort_keys=True).replace("Health Connect", "Apple Health")
    (out / f"words-{name}.json").write_text(text, encoding="utf-8")

shutil.copy(res.parent / "assets/dishes.json", out / "dishes.json")
shutil.copy(res.parents[3] / "THIRD_PARTY_NOTICES.md", out / "Licences.txt")

# Icons: Android's vector files as SVG, tinted where they are used.
icons = out / "Icons.xcassets"
shutil.rmtree(icons, ignore_errors=True)
icons.mkdir()
(icons / "Contents.json").write_text('{"info":{"author":"xcode","version":1}}')
have = set()
for file in sorted(list((res / "drawable").glob("ic_*.xml")) + list((res / "drawable").glob("hand_*.xml"))):
    xml = file.read_text(encoding="utf-8")
    if "<vector" not in xml or "<group" in xml: continue
    paths = ""
    for p in re.findall(r"<path(.*?)/>", xml, re.S):
        def g(a, d=None): return (re.search(rf'android:{a}="([^"]*)"', p) or [0, d])[1]
        def none(c): return not c or c.startswith("#00")
        fill, stroke = g("fillColor"), g("strokeColor")
        paths += f'<path d="{g("pathData")}" fill="{"none" if none(fill) else "#000"}"'
        if not none(stroke): paths += f' stroke="#000" stroke-width="{g("strokeWidth", "1.8")}" stroke-linecap="round" stroke-linejoin="round"'
        paths += (' fill-rule="evenodd"' if g("fillType") == "evenOdd" else "") + "/>"
    w, h = (re.search(rf'viewport{x}="([\d.]+)"', xml)[1] for x in ("Width", "Height"))
    folder = icons / f"{file.stem}.imageset"
    folder.mkdir()
    (folder / "i.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">{paths}</svg>')
    (folder / "Contents.json").write_text('{"images":[{"idiom":"universal","filename":"i.svg"}],"info":{"author":"xcode","version":1},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"template"}}')
    have.add(file.stem)

sounds = out / "Sounds"
shutil.rmtree(sounds, ignore_errors=True)
sounds.mkdir()
for wav in (res / "raw").glob("*.wav"): shutil.copy(wav, sounds)

# What the app asks for must exist, with as many values as the words take.
bad = []
for file in list((here / "App").glob("*.swift")) + list((here / "Island").glob("*.swift")):
    text = file.read_text(encoding="utf-8")
    for key in re.findall(r'\bSP?\("(\w+)"', text):
        if key not in languages["en"]: bad.append(f"{file.name}: no words called {key}")
    for icon in re.findall(r'"((?:ic|hand)_\w+)"', text):
        if icon not in have: bad.append(f"{file.name}: no icon called {icon}")
for key, v in own.items():
    if len(v) < 2 or not all(v): bad.append(f"words.json: {key} needs English and Egyptian")
if bad: sys.exit("\n".join(sorted(set(bad))))
print(len(english), "words,", len(have), "icons,", len(list(sounds.iterdir())), "sounds")

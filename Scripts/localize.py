#!/usr/bin/env python3
"""Keeps the words of Ahti in step with the code.

Finds every L("…") and say("…") in the sources, writes en.lproj from them and checks that ru.lproj
and uk.lproj hold the same keys with the same values in them. Exit 1 when a translation is missing,
left over or takes other values.

    Scripts/localize.py          # write en.lproj, sort and check ru and uk
    Scripts/localize.py --check  # write nothing
"""
import glob, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "Sources/AhtiCore/Resources/{}.lproj/Localizable.strings")
HEADERS = {"en": "Ahti in English: written by Scripts/localize.py from the code.", "ru": "Ahti по-русски", "uk": "Ahti українською"}
CALL = re.compile(r'(?<![\w.])(?:L|(?:\w+\.)?say)\((?:[^"\n]*?, )?"')
LINE = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
VALUE = re.compile(r"%(?:\d\$)?@")


def literal(text, i):
    """The key of the string literal that opens at i: every value in it is "%@"."""
    key, i = "", i + 1
    while text[i] != '"':
        if text.startswith("\\(", i):
            key, i, depth = key + "%@", i + 2, 1
            while depth:
                if text[i] == '"':
                    i = literal(text, i)[1]
                    continue
                depth += {"(": 1, ")": -1}.get(text[i], 0)
                i += 1
        elif text[i] == "\\":
            key, i = key + unquote(text[i:i + 2]), i + 2
        else:
            key, i = key + text[i], i + 1
    return key, i + 1


def keys():
    found = {}
    for path in sorted(glob.glob(os.path.join(ROOT, "Sources/*/*.swift"))):
        text = "\n".join("" if line.lstrip().startswith("//") else line for line in open(path, encoding="utf-8").read().split("\n"))
        for call in CALL.finditer(text):
            found.setdefault(literal(text, call.end() - 1)[0], os.path.basename(path))
    return found


def quote(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def unquote(text):
    return re.sub(r"\\(.)", lambda m: {"n": "\n"}.get(m.group(1), m.group(1)), text)


def read(language):
    lines = (LINE.match(line.strip()) for line in open(TABLE.format(language), encoding="utf-8"))
    return {unquote(m.group(1)): unquote(m.group(2)) for m in lines if m}


def text(language, table, order):
    lines, source = [f"/* {HEADERS[language]} */"], None
    for key, file in order.items():
        if file != source:
            source = file
            lines.append(f"\n/* {file} */")
        lines.append(f"{quote(key)} = {quote(table[key])};")
    return "\n".join(lines) + "\n"


def faults(language, table, order):
    for key, file in order.items():
        if key not in table:
            yield f"missing {key!r} ({file})"
        elif "|" in key:
            if table[key].count("|") != 2 or any(len(VALUE.findall(form)) != 1 for form in table[key].split("|")):
                yield f"needs three forms with one number each: {key!r}"
        elif len(VALUE.findall(key)) != len(VALUE.findall(table[key])):
            yield f"other values in {key!r}"
    for key in table:
        if key not in order:
            yield f"no longer in the code {key!r}"


def main():
    write, order, failed = "--check" not in sys.argv, keys(), False
    tables = {"en": {key: key for key in order}, "ru": read("ru"), "uk": read("uk")}
    for language, table in tables.items():
        if language == "en" and not write:
            table = read("en")
            found = [f"run Scripts/localize.py: {key!r}" for key in set(table) ^ set(order)]
        else:
            found = [] if language == "en" else list(faults(language, table, order))
        for fault in found:
            print(f"{language}: {fault}")
        failed = failed or bool(found)
        if write and not found:
            with open(TABLE.format(language), "w", encoding="utf-8") as file:
                file.write(text(language, table, order))
    print(f"{len(order)} phrases")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

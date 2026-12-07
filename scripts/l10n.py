#!/usr/bin/env python3
"""多语言工具。

  python3 scripts/l10n.py extract   # 扫源码里的 LText("中文", "English") / L("中文", "English")，写 l10n/strings.json
  python3 scripts/l10n.py check     # 检查各语言 l10n/<lang>.json：缺哪些、占位符数量对不对
  python3 scripts/l10n.py generate  # 生成 Sources/DiskKeeperCore/Generated/Translations.swift

键 = 英文原文，插值 \\(...) 写成 %@，字面量里的 % 写成 %%（和 LTemplate.key 一致）。
译文可以用 %1$@、%2$@ 调换参数顺序。
"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
L10N = ROOT / "l10n"
GENERATED = ROOT / "Sources/DiskKeeperCore/Generated/Translations.swift"
LANGUAGES = ["zh-Hant", "ja", "ko", "de", "fr", "es", "pt-BR", "it"]   # 中英在源码里
CALL = re.compile(r'(?<![A-Za-z0-9_.])(?:LText|L)\(')


def read_literal(s, i):
    """s[i] == '"'。返回 (key, display, 结束位置)。key 里插值是 %@，display 里是 {…}。"""
    assert s[i] == '"'
    i += 1
    key, display = [], []
    while i < len(s):
        c = s[i]
        if c == '"':
            return "".join(key), "".join(display), i + 1
        if c == "\\":
            n = s[i + 1]
            if n == "(":
                j = skip_interpolation(s, i + 2)
                key.append("%@")
                display.append("{" + s[i + 2:j - 1] + "}")
                i = j
                continue
            ch = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "0": "\0"}.get(n, n)
            key.append(ch.replace("%", "%%"))
            display.append(ch)
            i += 2
            continue
        key.append(c.replace("%", "%%"))
        display.append(c)
        i += 1
    raise ValueError("unterminated string")


def skip_interpolation(s, i):
    """i 在 \\( 之后；返回匹配的 ) 之后的位置（插值里可能有嵌套括号和字符串）。"""
    depth = 0
    while i < len(s):
        c = s[i]
        if c == '"':
            _, _, i = read_literal(s, i)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            if depth == 0:
                return i + 1
            depth -= 1
        i += 1
    raise ValueError("unterminated interpolation")


def skip_space(s, i):
    while i < len(s) and s[i] in " \t\r\n":
        i += 1
    return i


def extract():
    entries = {}
    for path in sorted((ROOT / "Sources").rglob("*.swift")):
        if "Generated" in path.parts or path.parent.name == "dk":
            continue
        s = path.read_text()
        for match in CALL.finditer(s):
            i = skip_space(s, match.end())
            if i >= len(s) or s[i] != '"':
                continue
            zh_key, zh_display, i = read_literal(s, i)
            i = skip_space(s, i)
            if i >= len(s) or s[i] != ",":
                continue
            i = skip_space(s, i + 1)
            if i >= len(s) or s[i] != '"':
                continue
            en_key, en_display, _ = read_literal(s, i)
            if not re.search(r"[A-Za-z]", en_key):
                continue   # 纯符号（" · "）不用翻
            entry = entries.setdefault(en_key, {"key": en_key, "en": en_display, "zh": zh_display, "files": []})
            rel = str(path.relative_to(ROOT))
            if rel not in entry["files"]:
                entry["files"].append(rel)
    L10N.mkdir(exist_ok=True)
    data = sorted(entries.values(), key=lambda e: e["key"])
    (L10N / "strings.json").write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n")
    print(f"extracted {len(data)} strings -> l10n/strings.json")


def placeholders(text):
    return len(re.findall(r"%(?:\d+\$)?@", text))


def check(strict=False):
    keys = {e["key"] for e in json.loads((L10N / "strings.json").read_text())}
    ok = True
    for lang in LANGUAGES:
        path = L10N / f"{lang}.json"
        table = json.loads(path.read_text()) if path.exists() else {}
        missing = [k for k in keys if k not in table]
        bad = [k for k, v in table.items() if k in keys and placeholders(v) != placeholders(k)]
        stale = [k for k in table if k not in keys]
        print(f"{lang:6} {len(keys) - len(missing):4}/{len(keys)}  missing {len(missing)}  bad-placeholders {len(bad)}  stale {len(stale)}")
        for k in bad[:5]:
            print(f"   bad: {k!r} -> {table[k]!r}")
        if missing or bad:
            ok = False
    if strict and not ok:
        sys.exit(1)


def swift_string(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r") + '"'


def generate():
    keys = {e["key"] for e in json.loads((L10N / "strings.json").read_text())}
    lines = ["// 由 scripts/l10n.py generate 生成，不要手改。改译文请改 l10n/<语言>.json。", "", "enum Translations {",
             "    static func lookup(language: String, key: String) -> String? {", "        switch language {"]
    for lang in LANGUAGES:
        lines.append(f'        case "{lang}": {ident(lang)}[key]')
    lines += ["        default: nil", "        }", "    }", ""]
    for lang in LANGUAGES:
        path = L10N / f"{lang}.json"
        table = json.loads(path.read_text()) if path.exists() else {}
        rows = [(k, v) for k, v in sorted(table.items()) if k in keys and placeholders(v) == placeholders(k)]
        lines.append(f"    static let {ident(lang)}: [String: String] = [")
        lines += [f"        {swift_string(k)}: {swift_string(v)}," for k, v in rows] or ["        :"]
        lines.append("    ]")
        lines.append("")
    lines.append("}")
    GENERATED.write_text("\n".join(lines) + "\n")
    print(f"generated {GENERATED.relative_to(ROOT)}")


def ident(lang):
    return lang.replace("-", "_").replace("zh_Hant", "zhHant").replace("pt_BR", "ptBR")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "extract"
    {"extract": extract, "check": lambda: check(strict="--strict" in sys.argv), "generate": generate}[command]()

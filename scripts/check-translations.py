#!/usr/bin/env python3
"""Проверяет переводы: scripts/check-translations.py [--wrap файл...]

Ищет в Sources/Basalt русские строки и сверяет их с Sources/Basalt/Translations.swift:
у каждой должны быть английский и немецкий текст с теми же подстановками {1}, {2}.
--wrap оборачивает найденные строки в tr(...).
"""
import glob, os, re, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
RUSSIAN = re.compile("[а-яёА-ЯЁ]")
SKIP = {"Snapshots.swift", "Translations.swift"}


def string(text, start, found, wrap):
    """Читает литерал с кавычки start. Возвращает конец и текст, где вложенные строки уже обработаны."""
    position, plain, output, count = start + 1, "", '"', 0
    while text[position] != '"':
        if text.startswith("\\(", position):
            depth, begin = 1, position + 2
            cursor = begin
            while depth:
                if text[cursor] == '"':
                    cursor = string(text, cursor, [], False)[0]
                    continue
                depth += {"(": 1, ")": -1}.get(text[cursor], 0)
                cursor += 1
            count += 1
            plain += "{%d}" % count
            output += "\\(" + code(text[begin:cursor - 1], found, wrap) + ")"
            position = cursor
        else:
            size = 2 if text[position] == "\\" else 1
            plain += text[position:position + size]
            output += text[position:position + size]
            position += size
    return position + 1, output + '"', plain


def code(text, found, wrap):
    output, position = "", 0
    while position < len(text):
        if text.startswith("//", position):
            end = text.find("\n", position)
            end = len(text) if end < 0 else end
            output += text[position:end]
            position = end
        elif text[position] == '"':
            before = output.rstrip()
            end, literal, plain = string(text, position, found, wrap)
            # «Русский» так и пишется на всех языках, а значения enum хранятся в настройках и на экран не попадают.
            line = output[output.rfind("\n") + 1:]
            if RUSSIAN.search(plain) and plain != "Русский" and not re.match(r"\s*case \w+ = .*$|\s*case \w+ = $", line):
                wrapped = before.endswith("tr(")
                found.append((plain, wrapped))
                literal = "tr(%s)" % literal if wrap and not wrapped else literal
            output += literal
            position = end
        else:
            output += text[position]
            position += 1
    return output


def table():
    """Блоки по три строки: русский, английский, немецкий."""
    path = os.path.join(ROOT, "Sources/Basalt/Translations.swift")
    if not os.path.exists(path):
        return {}, []
    body = open(path).read().split('#"""\n', 1)[1].split('\n"""#', 1)[0]
    result, problems = {}, []
    for block in re.split(r"\n\s*\n", body.strip()):
        lines = [line.strip() for line in block.split("\n")]
        if len(lines) != 3:
            problems.append("нужно три строки: " + lines[0])
            continue
        if lines[0] in result:
            problems.append("повтор: " + lines[0])
        marks = [sorted(re.findall(r"\{\d\}", line)) for line in lines]
        if not marks[0] == marks[1] == marks[2]:
            problems.append("разные подстановки: " + lines[0])
        if any(RUSSIAN.search(line) for line in lines[1:]):
            problems.append("русские буквы в переводе: " + lines[0])
        result[lines[0]] = lines[1:]
    return result, problems


def main():
    files = sys.argv[2:] if sys.argv[1:2] == ["--wrap"] else None
    if files:
        for path in files:
            text = open(path).read()
            open(path, "w").write(code(text, [], True))
        return 0
    known, problems = table()
    used = set()
    for path in sorted(glob.glob(os.path.join(ROOT, "Sources/Basalt/*.swift"))):
        if os.path.basename(path) in SKIP:
            continue
        found = []
        # Журнал читает разработчик, поэтому его строки не переводим: это вызовы Journal и строки с пометкой «// журнал».
        # «// не текст»: русские буквы, которых никто не видит, например раскладка клавиатуры.
        lines = [l for l in open(path).read().split("\n") if "Journal.shared" not in l and not l.rstrip().endswith(("// журнал", "// не текст"))]
        code("\n".join(lines), found, False)
        for plain, wrapped in found:
            used.add(plain)
            if not wrapped and "--list" not in sys.argv:
                problems.append("не переводится: %s: %s" % (os.path.basename(path), plain))
    # Эти тексты приходят готовыми строками, а не литералами в коде интерфейса.
    installer = open(os.path.join(ROOT, "Sources/WindowsEngine/EngineInstaller.swift")).read()
    used |= set(re.findall(r'case \w+ = "([^"]+)"', installer)) | set(re.findall(r'EngineProblem\.step\("([^"]+)"\)', installer))
    if "--list" in sys.argv:
        print("\n".join(sorted(used)))
        return 0
    problems += ["нет перевода: " + key for key in sorted(used - set(known))]
    problems += ["лишний перевод: " + key for key in sorted(set(known) - used)]
    print("\n".join(problems) if problems else "переводы в порядке: %d текстов" % len(known))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())

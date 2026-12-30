#!/usr/bin/env python3
"""Добавляет версию в список, который читает Basalt: scripts/appcast.py <файл> <версия> <номер> <адрес архива> <архив> <подпись> <новости>"""
import os, re, sys
from email.utils import formatdate

HEAD = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Basalt</title>
"""


def main():
    path, version, number, url, archive, signature, notes = sys.argv[1:8]
    text = open(notes, encoding="utf-8").read().strip()
    if "[en]" not in text:
        sys.exit("В новостях нет раздела [en]: его увидят все, для кого нет своего языка.")
    if "]]>" in text:
        sys.exit("В новостях не должно быть «]]>».")
    old = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
    items = [i for i in re.findall(r"<item>.*?</item>\n?", old, re.S) if "<sparkle:version>%s<" % number not in i]
    item = f"""<item>
<title>{version}</title>
<pubDate>{formatdate(usegmt=True)}</pubDate>
<sparkle:version>{number}</sparkle:version>
<sparkle:shortVersionString>{version}</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
<description sparkle:format="plain-text"><![CDATA[
{text}
]]></description>
<enclosure url="{url}" length="{os.path.getsize(archive)}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
</item>
"""
    # Прошлые версии Sparkle не нужны: он всегда ставит самую новую. Несколько оставляем для истории.
    with open(path, "w", encoding="utf-8") as file:
        file.write(HEAD + item + "".join(items[:4]) + "</channel>\n</rss>\n")


main()

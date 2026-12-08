#!/usr/bin/env python3
"""Валидация XML задачи Планировщика по настоящей XSD — без Windows.

Зачем: `schtasks /Create /XML` проверяет XML по схеме, и ошибки вида
"The task XML contains an unexpected node" стоят целого цикла CI. Схема
опубликована в документации Microsoft, поэтому ту же проверку можно делать
локально (и на ubuntu-раннере) за секунды.

Использование:
    python3 tools/validate_task_xsd.py task1.xml task2.xml ...

Требуется: python3 + lxml (pip install lxml).

Тонкость, на которой легко обжечься:
    taskType / settingsType / principalType объявлены через <xs:all> —
    порядок элементов внутри них НЕ важен;
    triggerBaseType объявлен через <xs:sequence> —
    порядок ВАЖЕН: Enabled, StartBoundary, EndBoundary, Repetition.
    Именно из-за этого падало "unexpected node" на <Enabled> после <StartBoundary>.
"""

from __future__ import annotations

import re
import sys
import tempfile
import urllib.request
from pathlib import Path

SCHEMA_DOC_URL = (
    "https://raw.githubusercontent.com/MicrosoftDocs/win32/docs/"
    "desktop-src/TaskSchd/task-scheduler-schema.md"
)
CACHE = Path(tempfile.gettempdir()) / "taskschedulerschema.xsd"


def fetch_schema() -> str:
    """Достаёт XSD из markdown-страницы документации (кэширует)."""
    if CACHE.exists():
        return CACHE.read_text(encoding="utf-8")

    with urllib.request.urlopen(SCHEMA_DOC_URL, timeout=30) as response:
        markdown = response.read().decode("utf-8")

    start = markdown.find("<xs:schema")
    end = markdown.find("</xs:schema>", start)
    if start < 0 or end < 0:
        raise SystemExit("Не удалось найти XSD в документации Microsoft")

    xsd = markdown[start:end + len("</xs:schema>")]
    CACHE.write_text(xsd, encoding="utf-8")
    return xsd


def _utf8_stdout() -> None:
    # Консоль Windows по умолчанию в cp1252/cp866: русский вывод падает с
    # UnicodeEncodeError. Принудительно пишем UTF-8 — логи CI это понимают.
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


def main(argv: list[str]) -> int:
    _utf8_stdout()

    if not argv:
        print(__doc__)
        return 2

    from lxml import etree

    xsd = fetch_schema()
    # В документации схема зафиксирована на version="1.3", а для Windows 7
    # нужен 1.2 — иначе получим ложную ошибку про атрибут version.
    xsd = re.sub(r'fixed="1\.3"', 'fixed="1.2"', xsd)

    schema_path = CACHE.with_name("taskschedulerschema12.xsd")
    schema_path.write_text(xsd, encoding="utf-8")

    try:
        schema = etree.XMLSchema(etree.parse(str(schema_path)))
    except etree.XMLSchemaParseError as exc:
        print(f"Схема не скомпилировалась: {exc}")
        return 2

    failed = 0
    for name in argv:
        try:
            doc = etree.parse(name)
        except etree.XMLSyntaxError as exc:
            print(f"{name}: не XML — {exc}")
            failed += 1
            continue

        if schema.validate(doc):
            print(f"{name}: ВАЛИДЕН")
            continue

        failed += 1
        print(f"{name}: ОШИБКИ")
        for error in schema.error_log:
            print(f"    строка {error.line}: {error.message[:200]}")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

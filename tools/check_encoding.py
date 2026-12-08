#!/usr/bin/env python3
"""Проверка кодировок и переводов строк.

Правила подобраны не случайно — это ровно те грабли, из-за которых кириллица
превращается в кракозябры при переносе проекта на Windows:

  * .ps1  — Windows PowerShell 5.1 читает файл без BOM как cp1251, поэтому BOM
            обязателен. Плюс CRLF, потому что часть редакторов ломает LF-only.
  * .vbs  — WSH разбирает кириллицу только из Unicode-файла (UTF-16 + BOM).
  * .bat  — cmd интерпретирует байты в кодовой странице консоли, поэтому в файле
            не должно быть ни одного не-ASCII байта.
  * .cs   — компилятор ждёт UTF-8 (с BOM или без).

Запуск:  python3 tools/check_encoding.py
"""

from __future__ import annotations

import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
BOM_UTF8 = b"\xef\xbb\xbf"
BOM_UTF16LE = b"\xff\xfe"

problems: list[str] = []
checked = 0


def rel(path: Path) -> str:
    try:
        return path.relative_to(REPO).as_posix()
    except ValueError:
        return str(path)


def report(path: Path, message: str) -> None:
    problems.append(f"{rel(path)}: {message}")


def mixed_eol(path: Path, raw: bytes) -> None:
    if b"\n" in raw and raw.count(b"\n") != raw.count(b"\r\n"):
        report(path, "смешаны CRLF и LF")


def check_ps1(path: Path) -> None:
    raw = path.read_bytes()
    if not raw.startswith(BOM_UTF8):
        report(path, "нет UTF-8 BOM — Windows PowerShell 5.1 прочитает файл как cp1251")
    body = raw[len(BOM_UTF8):] if raw.startswith(BOM_UTF8) else raw
    try:
        body.decode("utf-8")
    except UnicodeDecodeError as exc:
        report(path, f"не UTF-8: {exc}")
        return
    if b"\r\n" not in raw:
        report(path, "нет CRLF")
    mixed_eol(path, raw)


def check_vbs(path: Path) -> None:
    raw = path.read_bytes()
    if not raw.startswith(BOM_UTF16LE):
        report(path, "нет UTF-16LE BOM — WSH прочитает файл как cp1251")
        return
    try:
        raw[len(BOM_UTF16LE):].decode("utf-16-le")
    except UnicodeDecodeError as exc:
        report(path, f"не UTF-16LE: {exc}")


def check_bat(path: Path) -> None:
    raw = path.read_bytes()
    offenders = [(i, b) for i, b in enumerate(raw) if b > 0x7F]
    if offenders:
        pos, byte = offenders[0]
        report(
            path,
            f"{len(offenders)} не-ASCII байт (первый 0x{byte:02x} в позиции {pos}) — "
            "cmd разберёт их по кодовой странице консоли",
        )
    mixed_eol(path, raw)


def check_cs(path: Path) -> None:
    raw = path.read_bytes()
    if raw.startswith(BOM_UTF8):
        raw = raw[len(BOM_UTF8):]
    try:
        raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        report(path, f"не UTF-8: {exc}")


def check_text(path: Path) -> None:
    raw = path.read_bytes()
    if raw.startswith(BOM_UTF8):
        report(path, "BOM не нужен для этого типа файла")
        raw = raw[len(BOM_UTF8):]
    try:
        raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        report(path, f"не UTF-8: {exc}")


RULES = [
    ("powershell/*.ps1", check_ps1),
    ("simple/*.ps1", check_ps1),
    ("tools/*.psd1", check_ps1),
    ("tests/*.ps1", check_ps1),
    ("vbs/*.vbs", check_vbs),
    ("bat/*.bat", check_bat),
    ("csharp/**/*.cs", check_cs),
    ("*.md", check_text),
    (".github/workflows/*.yml", check_text),
    ("docs/*.md", check_text),
    ("tools/*.py", check_text),
    ("*.csproj", check_text),
]


def main() -> int:
    global checked
    for pattern, checker in RULES:
        for path in sorted(REPO.glob(pattern)):
            if not path.is_file():
                continue
            checked += 1
            checker(path)

    if problems:
        print("Кодировки/переводы строк: найдены проблемы\n")
        for item in problems:
            print(f"  - {item}")
        print("\nИсправление: см. README, раздел «Кодировки файлов».")
        return 1

    print(f"OK: проверено файлов — {checked}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

# BatGraUtils (BinTool)

`BatGraUtils` — консольная утилита для работы с бинарными файлами в стиле "швейцарского ножа":

- HEX-дамп (`--dump`)
- поиск по данным (`--search`)
- контрольные суммы (`--checksum`)
- разбиение и сборка файлов (`--split` / `--join`, алиас `--assemble`)
- архивирование и распаковка (`--archive` / `--extract`)

Реализация: один файл `BinTool.dpr`, совместим с **Delphi XE8**.

## Требования

- Delphi XE8 (Win32)
- штатные библиотеки Delphi XE8:
  - `System.Zip` (ZIP)
  - Indy (`IdHashMessageDigest`, `IdHashSHA`) для MD5/SHA1

Внешние зависимости не требуются.

## Сборка

### В IDE Delphi XE8

1. Откройте `BinTool.dpr`.
2. Выполните **Build**.

### Из командной строки

```bat
dcc32 BinTool.dpr
```

После сборки будет создан `BinTool.exe`.

## Базовое использование

```bat
BinTool.exe --help
BinTool.exe --dump --format=canonical --input=file.bin
BinTool.exe --search --type=string --ignore-case --pattern="hello" --input=file.bin
BinTool.exe --checksum --algo=md5 --input=file.bin
BinTool.exe --split --size=1024 --input=large.bin
BinTool.exe --assemble --output=recovered.bin
BinTool.exe --archive --format=zip --input=doc.txt --output=doc.zip
BinTool.exe --extract --input=archive.zip --output=folder\
```

## stdin / stdout

Там, где применимо, утилита умеет читать из `stdin` и писать в `stdout`:

- если `--input` не указан для `--dump`, `--search`, `--checksum`, `--split`, читаются данные из `stdin`;
- если `--output` не указан для текстовых режимов, вывод идет в `stdout`;
- `--dump --format=binary` выводит бинарные байты в `stdout` (или в файл через `--output`).

## Коды завершения

- `0` — успех
- `1` — ошибка аргументов
- `2` — ошибка ввода/вывода
- `3` — прочая ошибка выполнения

## Документация

- [QUICKSTART.md](QUICKSTART.md) — быстрый старт
- [USER_GUIDE.md](USER_GUIDE.md) — подробное руководство пользователя

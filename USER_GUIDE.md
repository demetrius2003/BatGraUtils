# Руководство пользователя BinTool

## 1. Назначение

`BinTool.exe` — консольная утилита для операций с бинарными данными:

- просмотр в HEX-форматах;
- поиск шаблонов;
- вычисление хешей;
- split/join файлов;
- архивация и распаковка.

Утилита разработана для Delphi XE8 и не требует внешних библиотек, кроме штатных модулей платформы.

## 2. Общий синтаксис

```text
BinTool.exe <команда> [опции]
```

### Основные команды

- `--dump`
- `--search`
- `--checksum`
- `--split`
- `--join` (алиас: `--assemble`)
- `--archive`
- `--extract`
- `--help` (также `-h` и `/?`)

### Общие опции

- `--input=<path>` — входной файл/путь (для `--archive` можно перечислять несколько значений через `;` или повторять `--input`; в PowerShell для `;` используйте кавычки)
- `--output=<path>` — путь результата (файл или каталог, в зависимости от команды)

## 3. Команда --dump

Показывает содержимое файла/потока.

```bat
BinTool.exe --dump --format=canonical --input=file.bin
```

### Опции

- `--format=standard`
  - адрес + HEX + ASCII
- `--format=compact`
  - только HEX без адресов
- `--format=canonical`
  - формат, близкий к `hexdump -C`
- `--format=binary`
  - сырой бинарный вывод

Если `--input` не задан, чтение идет из `stdin`.
Если `--output` не задан, текстовый дамп идет в `stdout`.

## 4. Команда --search

Поиск шаблона в байтовом массиве.

```bat
BinTool.exe --search --type=string --ignore-case --pattern="hello" --input=file.bin
```

### Опции

- `--type=string|hex|binary`
- `--pattern=<значение>`
- `--ignore-case` (только для `--type=string`)

### Форматы шаблонов

- `string`: обычная строка (UTF-8 байты)
- `hex`: последовательность hex-байт, например:
  - `DE AD BE EF`
  - `0xDEADBEEF`
  - `DE,AD,BE,EF`
- `binary`: строка из `0`/`1`, длина кратна 8:
  - `01010101 11110000`

### Формат результата

Для каждого совпадения выводятся:

- смещение в HEX (`0x00000000`);
- фрагмент данных (HEX + ASCII).

Если совпадений нет: `No matches found.`

## 5. Команда --checksum

Вычисление контрольной суммы.

```bat
BinTool.exe --checksum --algo=md5 --input=file.bin
```

### Опции

- `--algo=crc32|md5|sha1`

### Вывод

```text
<имя_источника> <HASH_IN_HEX>
```

Пример:

```text
file.bin 5EB63BBBE01EEED093CB22BB8F5ACDC3
```

Если `--input` отсутствует, читается `stdin`, и в выводе используется имя `<stdin>`.

## 6. Команда --split

Разбивает входной файл/поток на части фиксированного размера.

```bat
BinTool.exe --split --size=1024 --input=large.bin
```

### Опции

- `--size=<bytes>` (обязательный, положительное число)
- `--output=<folder>` (каталог для частей)

### Результат

Создаются файлы:

- `part_001.bin`
- `part_002.bin`
- `part_003.bin`
- ...

## 7. Команда --join / --assemble

Собирает файл из частей `part_*.bin`.

```bat
BinTool.exe --join --input=parts_folder --output=recovered.bin
```

или:

```bat
BinTool.exe --assemble --output=recovered.bin
```

### Поведение

- если `--input` не задан, используется текущий каталог;
- если `--output` не задан, создается `joined.bin` в каталоге частей;
- части сортируются по имени.

## 8. Команда --archive

Создает архив ZIP или TAR.

```bat
BinTool.exe --archive --format=zip --input=doc.txt --output=doc.zip
```

```bat
BinTool.exe --archive --format=tar --input=file1.bin --input=file2.bin --output=data.tar
```

### Опции

- `--format=zip|tar`
- `--input=<path>` (минимум один; можно несколько)
- `--output=<archive_path>`

### Поддержка входных путей

`--input` может указывать:

- отдельный файл;
- каталог (файлы будут собраны рекурсивно);
- wildcard (например, `logs\*.bin`).

## 9. Команда --extract

Распаковывает архив с автоопределением формата.

```bat
BinTool.exe --extract --input=archive.zip --output=out_folder\
```

### Поведение

- поддерживаются ZIP и TAR;
- формат определяется по сигнатуре файла (или расширению как fallback);
- если `--output` не задан, распаковка идет в текущий каталог.

## 10. stdin/stdout

Поддерживается потоковый ввод/вывод (где применимо):

- без `--input` у `--dump`, `--search`, `--checksum`, `--split` используется `stdin`;
- без `--output` текстовый результат печатается в `stdout`;
- для `--dump --format=binary` в `stdout` отправляются сырые байты.

## 11. Коды завершения и ошибки

### Коды

- `0` — успешно
- `1` — ошибка аргументов
- `2` — ошибка ввода/вывода
- `3` — ошибка выполнения

### Сообщения об ошибках

Ошибки выводятся в `stderr`, например:

- файл не найден;
- неверный формат/алгоритм;
- некорректный шаблон поиска;
- отсутствие частей для сборки.

## 12. Практические примеры

### HEX-дамп в файл

```bat
BinTool.exe --dump --format=standard --input=file.bin --output=dump.txt
```

### Поиск hex-последовательности

```bat
BinTool.exe --search --type=hex --pattern="DE AD BE EF" --input=file.bin
```

### SHA1 от stdin

```bat
BinTool.exe --checksum --algo=sha1 < file.bin
```

### Split из stdin в текущую папку

```bat
BinTool.exe --split --size=4096 < input.bin
```

### Архив из нескольких входов

```bat
BinTool.exe --archive --format=zip --input=doc.txt --input=images\*.png --output=package.zip
```

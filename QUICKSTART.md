# QUICKSTART

Минимальные шаги, чтобы начать пользоваться `BinTool.exe`.

## 1) Сборка

```bat
dcc32 BinTool.dpr
```

## 2) Проверка справки

```bat
BinTool.exe --help
```

## 3) Типовые сценарии

### HEX-дамп

```bat
BinTool.exe --dump --format=canonical --input=file.bin
```

Форматы:

- `standard` — адрес + HEX + ASCII
- `compact` — только HEX
- `canonical` — в стиле `hexdump -C`
- `binary` — сырой бинарный вывод

### Поиск

```bat
BinTool.exe --search --type=string --ignore-case --pattern="hello" --input=file.bin
```

Также доступны:

- `--type=hex` (пример: `--pattern="DE AD BE EF"`)
- `--type=binary` (пример: `--pattern="01010101 11110000"`)

### Контрольные суммы

```bat
BinTool.exe --checksum --algo=md5 --input=file.bin
BinTool.exe --checksum --algo=sha1 --input=file.bin
BinTool.exe --checksum --algo=crc32 --input=file.bin
```

### Разделение на части

```bat
BinTool.exe --split --size=1024 --input=large.bin
```

Создаются файлы `part_001.bin`, `part_002.bin`, ...

### Сборка из частей

```bat
BinTool.exe --assemble --output=recovered.bin
```

`--assemble` — алиас команды `--join`.

### Архивирование

```bat
BinTool.exe --archive --format=zip --input=doc.txt --output=doc.zip
BinTool.exe --archive --format=tar --input=file1.bin --input=file2.bin --output=data.tar
```

### Распаковка

```bat
BinTool.exe --extract --input=archive.zip --output=folder\
```

Формат архива определяется автоматически.

## 4) Вывод в файл

Для большинства текстовых режимов можно перенаправить результат:

```bat
BinTool.exe --dump --format=standard --input=file.bin --output=dump.txt
BinTool.exe --search --type=hex --pattern="DE AD BE EF" --input=file.bin --output=matches.txt
```

## 5) Полное руководство

См. [USER_GUIDE.md](USER_GUIDE.md).

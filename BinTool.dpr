program BinTool;

{$APPTYPE CONSOLE}

{
  BinTool (Batman's Granny Utils)

  Commands:
    --dump      HEX/Binary dump (standard|compact|canonical|binary)
    --search    Pattern search (string|hex|binary)
    --checksum  File checksums (crc32|md5|sha1)
    --split     Split into part_001.bin, part_002.bin...
    --join      Join part_*.bin files (alias: --assemble)
    --archive   Create archive (zip|tar)
    --extract   Extract archive with auto format detection
}

uses
  Winapi.Windows,
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.Types,
  System.IOUtils,
  System.Zip,
  System.DateUtils,
  IdHash,
  IdHashMessageDigest,
  IdHashSHA;

const
  EXIT_SUCCESS = 0;
  EXIT_INVALID_ARGUMENTS = 1;
  EXIT_IO_ERROR = 2;
  EXIT_RUNTIME_ERROR = 3;
  DUMP_WIDTH = 16;

type
  TAction = (acNone, acHelp, acDump, acSearch, acChecksum, acSplit, acJoin, acArchive, acExtract);

  EBinToolError = class(Exception)
  private
    FCode: Integer;
  public
    constructor Create(const Msg: string; ACode: Integer);
    property Code: Integer read FCode;
  end;

  TAppOptions = class
  public
    Action: TAction;
    FormatOption: string;
    SearchType: string;
    Algo: string;
    Pattern: string;
    IgnoreCase: Boolean;
    Size: Int64;
    Inputs: TStringList;
    Output: string;
    constructor Create;
    destructor Destroy; override;
  end;

constructor EBinToolError.Create(const Msg: string; ACode: Integer);
begin
  inherited Create(Msg);
  FCode := ACode;
end;

constructor TAppOptions.Create;
begin
  inherited Create;
  Action := acNone;
  FormatOption := '';
  SearchType := 'string';
  Algo := 'crc32';
  Pattern := '';
  IgnoreCase := False;
  Size := 0;
  Inputs := TStringList.Create;
  Output := '';
end;

destructor TAppOptions.Destroy;
begin
  Inputs.Free;
  inherited Destroy;
end;

procedure RaiseBinError(const Msg: string; ErrorCode: Integer);
begin
  raise EBinToolError.Create(Msg, ErrorCode);
end;

procedure WriteErrorLine(const Msg: string);
var
  S: AnsiString;
  Written: DWORD;
begin
  S := AnsiString(Msg + sLineBreak);
  if Length(S) > 0 then
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), S[1], Length(S), Written, nil);
end;

function MinInt(const A, B: Integer): Integer;
begin
  if A < B then
    Result := A
  else
    Result := B;
end;

function MaxIntValue(const A, B: Integer): Integer;
begin
  if A > B then
    Result := A
  else
    Result := B;
end;

function MinInt64(const A, B: Int64): Int64;
begin
  if A < B then
    Result := A
  else
    Result := B;
end;

function StartsWithDoubleDash(const S: string): Boolean;
begin
  Result := (Length(S) >= 2) and (S[1] = '-') and (S[2] = '-');
end;

function EndsWithPathDelimiter(const S: string): Boolean;
begin
  Result := (S <> '') and ((S[Length(S)] = '\') or (S[Length(S)] = '/'));
end;

function IsWildcardPattern(const S: string): Boolean;
begin
  Result := (Pos('*', S) > 0) or (Pos('?', S) > 0);
end;

function StripEnclosingQuotes(const S: string): string;
begin
  Result := S;
  if Length(Result) >= 2 then
  begin
    if ((Result[1] = '"') and (Result[Length(Result)] = '"')) or
       ((Result[1] = '''') and (Result[Length(Result)] = '''')) then
      Result := Copy(Result, 2, Length(Result) - 2);
  end;
end;

function ParseBoolValue(const Value: string): Boolean;
var
  L: string;
begin
  L := LowerCase(Trim(Value));
  if (L = '1') or (L = 'true') or (L = 'yes') or (L = 'on') then
    Exit(True);
  if (L = '0') or (L = 'false') or (L = 'no') or (L = 'off') then
    Exit(False);
  RaiseBinError('Invalid boolean value: ' + Value, EXIT_INVALID_ARGUMENTS);
  Result := False;
end;

procedure AddInputValues(const List: TStrings; const RawValue: string);
var
  Tokens: TStringList;
  Normalized: string;
  I: Integer;
  Item: string;
begin
  Tokens := TStringList.Create;
  try
    Normalized := StringReplace(RawValue, ',', ';', [rfReplaceAll]);
    Tokens.StrictDelimiter := True;
    Tokens.Delimiter := ';';
    Tokens.DelimitedText := Normalized;
    for I := 0 to Tokens.Count - 1 do
    begin
      Item := Trim(StripEnclosingQuotes(Tokens[I]));
      if Item <> '' then
        List.Add(Item);
    end;
  finally
    Tokens.Free;
  end;
end;

procedure SetPrimaryAction(const Options: TAppOptions; NewAction: TAction);
begin
  if Options.Action = acHelp then
    Exit;

  if (Options.Action <> acNone) and (Options.Action <> NewAction) then
    RaiseBinError('Only one primary command can be specified.', EXIT_INVALID_ARGUMENTS);

  Options.Action := NewAction;
end;

function ResolveOptionValue(const Key, InlineValue: string; HasInlineValue: Boolean;
  var ArgIndex: Integer): string;
begin
  if HasInlineValue then
    Exit(StripEnclosingQuotes(InlineValue));

  if (ArgIndex < ParamCount) and (not StartsWithDoubleDash(ParamStr(ArgIndex + 1))) then
  begin
    Inc(ArgIndex);
    Exit(StripEnclosingQuotes(ParamStr(ArgIndex)));
  end;

  RaiseBinError('Missing value for --' + Key, EXIT_INVALID_ARGUMENTS);
  Result := '';
end;

procedure ParseArguments(const Options: TAppOptions);
var
  I, EqPos: Integer;
  Arg, Key, Value: string;
  HasInlineValue: Boolean;
begin
  I := 1;
  while I <= ParamCount do
  begin
    Arg := ParamStr(I);

    if (Arg = '-h') or (Arg = '/?') then
    begin
      Options.Action := acHelp;
      Inc(I);
      Continue;
    end;

    if StartsWithDoubleDash(Arg) then
    begin
      EqPos := Pos('=', Arg);
      if EqPos > 0 then
      begin
        Key := LowerCase(Copy(Arg, 3, EqPos - 3));
        Value := Copy(Arg, EqPos + 1, MaxInt);
        HasInlineValue := True;
      end
      else
      begin
        Key := LowerCase(Copy(Arg, 3, MaxInt));
        Value := '';
        HasInlineValue := False;
      end;

      if (Key = 'help') then
        Options.Action := acHelp
      else if (Key = 'dump') then
        SetPrimaryAction(Options, acDump)
      else if (Key = 'search') then
        SetPrimaryAction(Options, acSearch)
      else if (Key = 'checksum') then
        SetPrimaryAction(Options, acChecksum)
      else if (Key = 'split') then
        SetPrimaryAction(Options, acSplit)
      else if (Key = 'join') or (Key = 'assemble') then
        SetPrimaryAction(Options, acJoin)
      else if (Key = 'archive') then
        SetPrimaryAction(Options, acArchive)
      else if (Key = 'extract') then
        SetPrimaryAction(Options, acExtract)
      else if (Key = 'format') then
        Options.FormatOption := LowerCase(ResolveOptionValue('format', Value, HasInlineValue, I))
      else if (Key = 'type') then
        Options.SearchType := LowerCase(ResolveOptionValue('type', Value, HasInlineValue, I))
      else if (Key = 'algo') then
        Options.Algo := LowerCase(ResolveOptionValue('algo', Value, HasInlineValue, I))
      else if (Key = 'pattern') then
        Options.Pattern := ResolveOptionValue('pattern', Value, HasInlineValue, I)
      else if (Key = 'input') then
        AddInputValues(Options.Inputs, ResolveOptionValue('input', Value, HasInlineValue, I))
      else if (Key = 'output') then
        Options.Output := ResolveOptionValue('output', Value, HasInlineValue, I)
      else if (Key = 'size') then
      begin
        Value := ResolveOptionValue('size', Value, HasInlineValue, I);
        if not TryStrToInt64(Value, Options.Size) then
          RaiseBinError('Invalid --size value: ' + Value, EXIT_INVALID_ARGUMENTS);
      end
      else if (Key = 'ignore-case') then
      begin
        if HasInlineValue then
          Options.IgnoreCase := ParseBoolValue(Value)
        else
          Options.IgnoreCase := True;
      end
      else
        RaiseBinError('Unknown option: --' + Key, EXIT_INVALID_ARGUMENTS);
    end
    else
      AddInputValues(Options.Inputs, Arg);

    Inc(I);
  end;
end;

procedure ValidateOptions(const Options: TAppOptions);
var
  Fmt, S: string;
begin
  if Options.Action = acNone then
  begin
    Options.Action := acHelp;
    Exit;
  end;

  case Options.Action of
    acHelp:
      Exit;

    acDump:
      begin
        Fmt := Options.FormatOption;
        if Fmt = '' then
        begin
          Fmt := 'standard';
          Options.FormatOption := Fmt;
        end;
        if (Fmt <> 'standard') and (Fmt <> 'compact') and (Fmt <> 'canonical') and (Fmt <> 'binary') then
          RaiseBinError('Invalid dump format. Use standard|compact|canonical|binary.', EXIT_INVALID_ARGUMENTS);
        if Options.Inputs.Count > 1 then
          RaiseBinError('--dump supports one input file or stdin.', EXIT_INVALID_ARGUMENTS);
      end;

    acSearch:
      begin
        if Options.Pattern = '' then
          RaiseBinError('--search requires --pattern.', EXIT_INVALID_ARGUMENTS);
        S := LowerCase(Options.SearchType);
        if S = '' then
        begin
          S := 'string';
          Options.SearchType := S;
        end;
        if (S <> 'string') and (S <> 'hex') and (S <> 'binary') then
          RaiseBinError('Invalid search type. Use string|hex|binary.', EXIT_INVALID_ARGUMENTS);
        if Options.IgnoreCase and (S <> 'string') then
          RaiseBinError('--ignore-case is valid only for --type=string.', EXIT_INVALID_ARGUMENTS);
        if Options.Inputs.Count > 1 then
          RaiseBinError('--search supports one input file or stdin.', EXIT_INVALID_ARGUMENTS);
      end;

    acChecksum:
      begin
        S := LowerCase(Options.Algo);
        if S = '' then
        begin
          S := 'crc32';
          Options.Algo := S;
        end;
        if (S <> 'crc32') and (S <> 'md5') and (S <> 'sha1') then
          RaiseBinError('Invalid checksum algorithm. Use crc32|md5|sha1.', EXIT_INVALID_ARGUMENTS);
        if Options.Inputs.Count > 1 then
          RaiseBinError('--checksum supports one input file or stdin.', EXIT_INVALID_ARGUMENTS);
      end;

    acSplit:
      begin
        if Options.Size <= 0 then
          RaiseBinError('--split requires positive --size value.', EXIT_INVALID_ARGUMENTS);
        if Options.Inputs.Count > 1 then
          RaiseBinError('--split supports one input file or stdin.', EXIT_INVALID_ARGUMENTS);
      end;

    acJoin:
      begin
        if Options.Inputs.Count > 1 then
          RaiseBinError('--join supports one folder (or no input for current folder).', EXIT_INVALID_ARGUMENTS);
      end;

    acArchive:
      begin
        Fmt := Options.FormatOption;
        if Fmt = '' then
        begin
          Fmt := 'zip';
          Options.FormatOption := Fmt;
        end;
        if (Fmt <> 'zip') and (Fmt <> 'tar') then
          RaiseBinError('Invalid archive format. Use zip|tar.', EXIT_INVALID_ARGUMENTS);
        if Options.Inputs.Count = 0 then
          RaiseBinError('--archive requires at least one input path.', EXIT_INVALID_ARGUMENTS);
      end;

    acExtract:
      begin
        if Options.Inputs.Count <> 1 then
          RaiseBinError('--extract requires exactly one --input archive file.', EXIT_INVALID_ARGUMENTS);
      end;
  end;
end;

procedure PrintHelp;
begin
  Writeln(' ____        _     ____               _ _ _     ');
  Writeln('| __ )  __ _| |_  / ___|_ __ __ _ _ _(_) | |_   ');
  Writeln('|  _ \ / _` | __|| |  _| ''__/ _` | ''__| | | __|  ');
  Writeln('| |_) | (_| | |_ | |_| | | | (_| | |  | | | |_   ');
  Writeln('|____/ \__,_|\__(_)____|_|  \__,_|_|  |_|_|\__|  ');
  Writeln('              Batman''s Granny Utils');
  Writeln;
  Writeln('Usage:');
  Writeln('  BinTool.exe <command> [options]');
  Writeln;
  Writeln('Commands:');
  Writeln('  --dump                Dump input in selected format');
  Writeln('  --search              Search for pattern in input');
  Writeln('  --checksum            Calculate checksum/hash');
  Writeln('  --split               Split file/stdin into parts');
  Writeln('  --join                Join part_*.bin files (alias: --assemble)');
  Writeln('  --archive             Create zip or tar archive');
  Writeln('  --extract             Extract archive (auto-detect format)');
  Writeln('  --help, -h, /?        Show this help');
  Writeln;
  Writeln('Common options:');
  Writeln('  --input=<path>        Input file/path (repeat or ";"-separate for archive)');
  Writeln('  --output=<path>       Output file/folder (depends on command)');
  Writeln;
  Writeln('Dump options:');
  Writeln('  --format=standard|compact|canonical|binary');
  Writeln;
  Writeln('Search options:');
  Writeln('  --type=string|hex|binary');
  Writeln('  --pattern=<value>');
  Writeln('  --ignore-case');
  Writeln;
  Writeln('Checksum options:');
  Writeln('  --algo=crc32|md5|sha1');
  Writeln;
  Writeln('Split options:');
  Writeln('  --size=<bytes>');
  Writeln;
  Writeln('Archive options:');
  Writeln('  --format=zip|tar');
  Writeln;
  Writeln('Examples:');
  Writeln('  BinTool.exe --dump --format=canonical --input=file.bin');
  Writeln('  BinTool.exe --search --type=string --ignore-case --pattern="hello" --input=file.bin');
  Writeln('  BinTool.exe --checksum --algo=md5 --input=file.bin');
  Writeln('  BinTool.exe --split --size=1024 --input=large.bin');
  Writeln('  BinTool.exe --assemble --output=recovered.bin');
  Writeln('  BinTool.exe --archive --format=zip --input=doc.txt --output=doc.zip');
  Writeln('  BinTool.exe --extract --input=archive.zip --output=folder\');
end;

procedure EnsureDirectoryExists(const DirPath: string);
begin
  if DirPath = '' then
    Exit;
  if not TDirectory.Exists(DirPath) then
    ForceDirectories(DirPath);
end;

procedure EnsureParentDirForFile(const FileName: string);
var
  Dir: string;
begin
  Dir := ExtractFilePath(FileName);
  if Dir <> '' then
    EnsureDirectoryExists(Dir);
end;

function ReadAllBytesFromStream(AStream: TStream): TBytes;
var
  Memory: TMemoryStream;
begin
  Memory := TMemoryStream.Create;
  try
    Memory.CopyFrom(AStream, 0);
    SetLength(Result, Memory.Size);
    if Memory.Size > 0 then
      Move(Memory.Memory^, Result[0], Memory.Size);
  finally
    Memory.Free;
  end;
end;

function ReadAllStdInBytes: TBytes;
var
  StdInStream: THandleStream;
begin
  StdInStream := THandleStream.Create(GetStdHandle(STD_INPUT_HANDLE));
  try
    Result := ReadAllBytesFromStream(StdInStream);
  finally
    StdInStream.Free;
  end;
end;

function LoadInputBytes(const Options: TAppOptions; out SourceName: string): TBytes;
var
  InputPath: string;
begin
  if Options.Inputs.Count = 0 then
  begin
    SourceName := '<stdin>';
    Exit(ReadAllStdInBytes);
  end;

  if Options.Inputs.Count <> 1 then
    RaiseBinError('Expected exactly one input file.', EXIT_INVALID_ARGUMENTS);

  InputPath := Options.Inputs[0];
  if not TFile.Exists(InputPath) then
    RaiseBinError('Input file not found: ' + InputPath, EXIT_IO_ERROR);

  SourceName := InputPath;
  Result := TFile.ReadAllBytes(InputPath);
end;

procedure WriteBytesToStdOut(const Data: TBytes);
var
  Written: DWORD;
begin
  if Length(Data) = 0 then
    Exit;
  if not WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), Data[0], Length(Data), Written, nil) then
    RaiseBinError('Failed to write binary output to stdout.', EXIT_IO_ERROR);
end;

procedure SaveBytesOutput(const OutputPath: string; const Data: TBytes);
begin
  if OutputPath = '' then
    WriteBytesToStdOut(Data)
  else
  begin
    EnsureParentDirForFile(OutputPath);
    TFile.WriteAllBytes(OutputPath, Data);
  end;
end;

function CreateOptionalWriter(const OutputPath: string): TStreamWriter;
begin
  if OutputPath = '' then
    Exit(nil);
  EnsureParentDirForFile(OutputPath);
  Result := TStreamWriter.Create(OutputPath, False, TEncoding.UTF8);
end;

procedure EmitLine(const Writer: TStreamWriter; const Line: string);
begin
  if Assigned(Writer) then
    Writer.WriteLine(Line)
  else
    Writeln(Line);
end;

function PrintableChar(const B: Byte): Char;
begin
  if (B >= 32) and (B <= 126) then
    Result := Char(B)
  else
    Result := '.';
end;

function BuildHexAsciiFragment(const Data: TBytes; Offset, Count: Integer): string;
var
  I: Integer;
  HexPart, AsciiPart: string;
begin
  HexPart := '';
  AsciiPart := '';
  for I := 0 to Count - 1 do
  begin
    if I > 0 then
      HexPart := HexPart + ' ';
    HexPart := HexPart + IntToHex(Data[Offset + I], 2);
    AsciiPart := AsciiPart + PrintableChar(Data[Offset + I]);
  end;
  Result := HexPart + ' |' + AsciiPart + '|';
end;

procedure DumpStandard(const Data: TBytes; const Writer: TStreamWriter);
var
  Offset, Count, I: Integer;
  HexPart, AsciiPart: string;
begin
  Offset := 0;
  while Offset < Length(Data) do
  begin
    Count := MinInt(DUMP_WIDTH, Length(Data) - Offset);
    HexPart := '';
    AsciiPart := '';
    for I := 0 to DUMP_WIDTH - 1 do
    begin
      if I < Count then
      begin
        HexPart := HexPart + IntToHex(Data[Offset + I], 2) + ' ';
        AsciiPart := AsciiPart + PrintableChar(Data[Offset + I]);
      end
      else
      begin
        HexPart := HexPart + '   ';
        AsciiPart := AsciiPart + ' ';
      end;
    end;
    EmitLine(Writer, IntToHex(Offset, 8) + '  ' + HexPart + ' ' + AsciiPart);
    Inc(Offset, Count);
  end;
end;

procedure DumpCompact(const Data: TBytes; const Writer: TStreamWriter);
var
  Offset, Count, I: Integer;
  Line: string;
begin
  Offset := 0;
  while Offset < Length(Data) do
  begin
    Count := MinInt(DUMP_WIDTH, Length(Data) - Offset);
    Line := '';
    for I := 0 to Count - 1 do
    begin
      if I > 0 then
        Line := Line + ' ';
      Line := Line + IntToHex(Data[Offset + I], 2);
    end;
    EmitLine(Writer, Line);
    Inc(Offset, Count);
  end;
end;

procedure DumpCanonical(const Data: TBytes; const Writer: TStreamWriter);
var
  Offset, Count, I: Integer;
  HexPart, AsciiPart: string;
begin
  Offset := 0;
  while Offset < Length(Data) do
  begin
    Count := MinInt(DUMP_WIDTH, Length(Data) - Offset);
    HexPart := '';
    AsciiPart := '';

    for I := 0 to DUMP_WIDTH - 1 do
    begin
      if I < Count then
      begin
        HexPart := HexPart + IntToHex(Data[Offset + I], 2);
        AsciiPart := AsciiPart + PrintableChar(Data[Offset + I]);
      end
      else
      begin
        HexPart := HexPart + '  ';
        AsciiPart := AsciiPart + ' ';
      end;

      if I <> DUMP_WIDTH - 1 then
        HexPart := HexPart + ' ';
      if I = 7 then
        HexPart := HexPart + ' ';
    end;

    EmitLine(Writer, IntToHex(Offset, 8) + '  ' + HexPart + ' |' + AsciiPart + '|');
    Inc(Offset, Count);
  end;

  EmitLine(Writer, IntToHex(Length(Data), 8));
end;

procedure PerformDump(const Options: TAppOptions);
var
  Data: TBytes;
  Writer: TStreamWriter;
  SourceName: string;
begin
  Data := LoadInputBytes(Options, SourceName);

  if Options.FormatOption = 'binary' then
  begin
    SaveBytesOutput(Options.Output, Data);
    Exit;
  end;

  Writer := CreateOptionalWriter(Options.Output);
  try
    if Options.FormatOption = 'standard' then
      DumpStandard(Data, Writer)
    else if Options.FormatOption = 'compact' then
      DumpCompact(Data, Writer)
    else if Options.FormatOption = 'canonical' then
      DumpCanonical(Data, Writer)
    else
      RaiseBinError('Unsupported dump format: ' + Options.FormatOption, EXIT_INVALID_ARGUMENTS);
  finally
    Writer.Free;
  end;
end;

function HexDigitValue(const C: Char): Integer;
begin
  if (C >= '0') and (C <= '9') then
    Exit(Ord(C) - Ord('0'));
  if (C >= 'a') and (C <= 'f') then
    Exit(Ord(C) - Ord('a') + 10);
  if (C >= 'A') and (C <= 'F') then
    Exit(Ord(C) - Ord('A') + 10);
  Result := -1;
end;

function ParseHexPattern(const Pattern: string): TBytes;
var
  Clean: string;
  I, Hi, Lo: Integer;
  C: Char;
begin
  Clean := '';
  I := 1;
  while I <= Length(Pattern) do
  begin
    C := Pattern[I];
    if (C = '0') and (I < Length(Pattern)) and ((Pattern[I + 1] = 'x') or (Pattern[I + 1] = 'X')) then
    begin
      Inc(I, 2);
      Continue;
    end;

    if HexDigitValue(C) >= 0 then
    begin
      Clean := Clean + C;
      Inc(I);
      Continue;
    end;

    if CharInSet(C, [' ', #9, #10, #13, ',', ';', ':', '-', '_']) then
    begin
      Inc(I);
      Continue;
    end;

    RaiseBinError('Invalid hex pattern character: "' + C + '"', EXIT_INVALID_ARGUMENTS);
  end;

  if Clean = '' then
    RaiseBinError('Hex pattern is empty.', EXIT_INVALID_ARGUMENTS);

  if Odd(Length(Clean)) then
    RaiseBinError('Hex pattern must contain an even number of hex digits.', EXIT_INVALID_ARGUMENTS);

  SetLength(Result, Length(Clean) div 2);
  for I := 0 to Length(Result) - 1 do
  begin
    Hi := HexDigitValue(Clean[I * 2 + 1]);
    Lo := HexDigitValue(Clean[I * 2 + 2]);
    Result[I] := Byte((Hi shl 4) or Lo);
  end;
end;

function ParseBinaryPattern(const Pattern: string): TBytes;
var
  Clean: string;
  I, J, BitValue: Integer;
  C: Char;
  B: Byte;
begin
  Clean := '';
  for I := 1 to Length(Pattern) do
  begin
    C := Pattern[I];
    if (C = '0') or (C = '1') then
      Clean := Clean + C
    else if CharInSet(C, [' ', #9, #10, #13, ',', ';', ':', '-', '_']) then
      Continue
    else
      RaiseBinError('Invalid binary pattern character: "' + C + '"', EXIT_INVALID_ARGUMENTS);
  end;

  if Clean = '' then
    RaiseBinError('Binary pattern is empty.', EXIT_INVALID_ARGUMENTS);

  if (Length(Clean) mod 8) <> 0 then
    RaiseBinError('Binary pattern length must be a multiple of 8 bits.', EXIT_INVALID_ARGUMENTS);

  SetLength(Result, Length(Clean) div 8);
  for I := 0 to Length(Result) - 1 do
  begin
    B := 0;
    for J := 0 to 7 do
    begin
      BitValue := Ord(Clean[I * 8 + J + 1]) - Ord('0');
      B := (B shl 1) or Byte(BitValue);
    end;
    Result[I] := B;
  end;
end;

function LowerAsciiByte(const B: Byte): Byte;
begin
  if (B >= Ord('A')) and (B <= Ord('Z')) then
    Result := B + 32
  else
    Result := B;
end;

function MatchAt(const Data, Pattern: TBytes; Offset: Integer; IgnoreCase: Boolean): Boolean;
var
  I: Integer;
begin
  for I := 0 to Length(Pattern) - 1 do
  begin
    if IgnoreCase then
    begin
      if LowerAsciiByte(Data[Offset + I]) <> LowerAsciiByte(Pattern[I]) then
        Exit(False);
    end
    else if Data[Offset + I] <> Pattern[I] then
      Exit(False);
  end;
  Result := True;
end;

procedure PerformSearch(const Options: TAppOptions);
var
  Data, PatternBytes: TBytes;
  I, FragLen, FoundCount: Integer;
  Writer: TStreamWriter;
  SourceName: string;
  SearchKind, Line: string;
begin
  Data := LoadInputBytes(Options, SourceName);
  SearchKind := LowerCase(Options.SearchType);

  if SearchKind = 'string' then
    PatternBytes := TEncoding.UTF8.GetBytes(Options.Pattern)
  else if SearchKind = 'hex' then
    PatternBytes := ParseHexPattern(Options.Pattern)
  else if SearchKind = 'binary' then
    PatternBytes := ParseBinaryPattern(Options.Pattern)
  else
    RaiseBinError('Unsupported search type: ' + SearchKind, EXIT_INVALID_ARGUMENTS);

  if Length(PatternBytes) = 0 then
    RaiseBinError('Search pattern resolved to empty data.', EXIT_INVALID_ARGUMENTS);

  Writer := CreateOptionalWriter(Options.Output);
  try
    FoundCount := 0;
    if Length(Data) >= Length(PatternBytes) then
    begin
      for I := 0 to Length(Data) - Length(PatternBytes) do
      begin
        if MatchAt(Data, PatternBytes, I, Options.IgnoreCase) then
        begin
          Inc(FoundCount);
          FragLen := MinInt(Length(Data) - I, MaxIntValue(Length(PatternBytes), 16));
          FragLen := MinInt(FragLen, 32);
          Line := '0x' + IntToHex(I, 8) + '  ' + BuildHexAsciiFragment(Data, I, FragLen);
          EmitLine(Writer, Line);
        end;
      end;
    end;

    if FoundCount = 0 then
      EmitLine(Writer, 'No matches found.');
  finally
    Writer.Free;
  end;
end;

function CalcCRC32(const Data: TBytes): Cardinal;
var
  CRC: Cardinal;
  I, J: Integer;
begin
  CRC := $FFFFFFFF;
  for I := 0 to Length(Data) - 1 do
  begin
    CRC := CRC xor Data[I];
    for J := 0 to 7 do
    begin
      if (CRC and 1) <> 0 then
        CRC := (CRC shr 1) xor $EDB88320
      else
        CRC := CRC shr 1;
    end;
  end;
  Result := not CRC;
end;

function HashMD5(const Data: TBytes): string;
var
  Hash: TIdHashMessageDigest5;
  BytesStream: TBytesStream;
begin
  Hash := TIdHashMessageDigest5.Create;
  BytesStream := TBytesStream.Create(Data);
  try
    BytesStream.Position := 0;
    Result := UpperCase(Hash.HashStreamAsHex(BytesStream));
  finally
    BytesStream.Free;
    Hash.Free;
  end;
end;

function HashSHA1(const Data: TBytes): string;
var
  Hash: TIdHashSHA1;
  BytesStream: TBytesStream;
begin
  Hash := TIdHashSHA1.Create;
  BytesStream := TBytesStream.Create(Data);
  try
    BytesStream.Position := 0;
    Result := UpperCase(Hash.HashStreamAsHex(BytesStream));
  finally
    BytesStream.Free;
    Hash.Free;
  end;
end;

procedure PerformChecksum(const Options: TAppOptions);
var
  Data: TBytes;
  SourceName, HashValue, AlgoName: string;
  Writer: TStreamWriter;
begin
  Data := LoadInputBytes(Options, SourceName);
  AlgoName := LowerCase(Options.Algo);

  if AlgoName = 'crc32' then
    HashValue := IntToHex(CalcCRC32(Data), 8)
  else if AlgoName = 'md5' then
    HashValue := HashMD5(Data)
  else if AlgoName = 'sha1' then
    HashValue := HashSHA1(Data)
  else
    RaiseBinError('Unsupported checksum algorithm: ' + AlgoName, EXIT_INVALID_ARGUMENTS);

  Writer := CreateOptionalWriter(Options.Output);
  try
    EmitLine(Writer, SourceName + ' ' + HashValue);
  finally
    Writer.Free;
  end;
end;

procedure PerformSplit(const Options: TAppOptions);
const
  BUFFER_SIZE = 64 * 1024;
var
  InputStream: TStream;
  PartStream: TFileStream;
  OutDir, InputPath, PartFileName: string;
  Buffer: TBytes;
  BytesInPart, PartSize, Remaining: Int64;
  ReadCount, ToRead: Integer;
  PartIndex, CreatedCount: Integer;
  UseStdIn: Boolean;
begin
  UseStdIn := Options.Inputs.Count = 0;
  if UseStdIn then
    InputStream := THandleStream.Create(GetStdHandle(STD_INPUT_HANDLE))
  else
  begin
    InputPath := Options.Inputs[0];
    if not TFile.Exists(InputPath) then
      RaiseBinError('Input file not found: ' + InputPath, EXIT_IO_ERROR);
    InputStream := TFileStream.Create(InputPath, fmOpenRead or fmShareDenyWrite);
  end;

  try
    if Options.Output <> '' then
      OutDir := Options.Output
    else if (not UseStdIn) and (ExtractFilePath(InputPath) <> '') then
      OutDir := ExtractFilePath(InputPath)
    else
      OutDir := TDirectory.GetCurrentDirectory;

    EnsureDirectoryExists(OutDir);

    PartSize := Options.Size;
    SetLength(Buffer, BUFFER_SIZE);
    PartIndex := 1;
    CreatedCount := 0;

    while True do
    begin
      PartFileName := TPath.Combine(OutDir, Format('part_%.3d.bin', [PartIndex]));
      PartStream := TFileStream.Create(PartFileName, fmCreate);
      try
        BytesInPart := 0;
        ReadCount := 0;
        while BytesInPart < PartSize do
        begin
          Remaining := PartSize - BytesInPart;
          ToRead := Integer(MinInt64(BUFFER_SIZE, Remaining));
          ReadCount := InputStream.Read(Buffer[0], ToRead);
          if ReadCount = 0 then
            Break;
          PartStream.WriteBuffer(Buffer[0], ReadCount);
          Inc(BytesInPart, ReadCount);
        end;
      finally
        PartStream.Free;
      end;

      if BytesInPart = 0 then
      begin
        TFile.Delete(PartFileName);
        Break;
      end;

      Inc(CreatedCount);
      Inc(PartIndex);

      if ReadCount = 0 then
        Break;
    end;

    if CreatedCount = 0 then
      RaiseBinError('No input data to split.', EXIT_IO_ERROR);

    Writeln('Created ', CreatedCount, ' part(s) in ', OutDir);
  finally
    InputStream.Free;
  end;
end;

procedure PerformJoin(const Options: TAppOptions);
const
  BUFFER_SIZE = 64 * 1024;
var
  Folder, SourcePath, OutputFile: string;
  FilesArray: TStringDynArray;
  Parts: TStringList;
  OutStream: TFileStream;
  InStream: TFileStream;
  Buffer: TBytes;
  I, ReadCount: Integer;
begin
  if Options.Inputs.Count = 0 then
    Folder := TDirectory.GetCurrentDirectory
  else
  begin
    SourcePath := Options.Inputs[0];
    if TDirectory.Exists(SourcePath) then
      Folder := SourcePath
    else if TFile.Exists(SourcePath) then
      Folder := ExtractFilePath(SourcePath)
    else
      Folder := SourcePath;
  end;

  if Folder = '' then
    Folder := TDirectory.GetCurrentDirectory;

  if not TDirectory.Exists(Folder) then
    RaiseBinError('Folder not found for join: ' + Folder, EXIT_IO_ERROR);

  FilesArray := TDirectory.GetFiles(Folder, 'part_*.bin', TSearchOption.soTopDirectoryOnly);
  if Length(FilesArray) = 0 then
    RaiseBinError('No part_*.bin files found in: ' + Folder, EXIT_IO_ERROR);

  Parts := TStringList.Create;
  try
    for I := 0 to Length(FilesArray) - 1 do
      Parts.Add(FilesArray[I]);
    Parts.Sort;

    if Options.Output <> '' then
      OutputFile := Options.Output
    else
      OutputFile := TPath.Combine(Folder, 'joined.bin');

    EnsureParentDirForFile(OutputFile);
    OutStream := TFileStream.Create(OutputFile, fmCreate);
    try
      SetLength(Buffer, BUFFER_SIZE);
      for I := 0 to Parts.Count - 1 do
      begin
        InStream := TFileStream.Create(Parts[I], fmOpenRead or fmShareDenyWrite);
        try
          repeat
            ReadCount := InStream.Read(Buffer[0], BUFFER_SIZE);
            if ReadCount > 0 then
              OutStream.WriteBuffer(Buffer[0], ReadCount);
          until ReadCount = 0;
        finally
          InStream.Free;
        end;
      end;
    finally
      OutStream.Free;
    end;
  finally
    Parts.Free;
  end;

  Writeln('Joined ', Length(FilesArray), ' part(s) into ', OutputFile);
end;

procedure CollectFilesFromSpec(const Spec: string; const Dest: TStrings);
var
  FullSpec, Dir, Pattern: string;
  Files: TStringDynArray;
  I: Integer;
begin
  FullSpec := StripEnclosingQuotes(Spec);
  if FullSpec = '' then
    Exit;

  if IsWildcardPattern(FullSpec) then
  begin
    Dir := ExtractFilePath(FullSpec);
    if Dir = '' then
      Dir := TDirectory.GetCurrentDirectory;
    Pattern := ExtractFileName(FullSpec);
    if Pattern = '' then
      Pattern := '*';
    Files := TDirectory.GetFiles(Dir, Pattern, TSearchOption.soTopDirectoryOnly);
    for I := 0 to Length(Files) - 1 do
      Dest.Add(Files[I]);
    Exit;
  end;

  if TDirectory.Exists(FullSpec) then
  begin
    Files := TDirectory.GetFiles(FullSpec, '*', TSearchOption.soAllDirectories);
    for I := 0 to Length(Files) - 1 do
      Dest.Add(Files[I]);
    Exit;
  end;

  if TFile.Exists(FullSpec) then
  begin
    Dest.Add(TPath.GetFullPath(FullSpec));
    Exit;
  end;

  RaiseBinError('Input path not found: ' + FullSpec, EXIT_IO_ERROR);
end;

procedure DeduplicateStringList(const List: TStringList);
var
  I: Integer;
begin
  List.Sort;
  for I := List.Count - 1 downto 1 do
    if SameText(List[I], List[I - 1]) then
      List.Delete(I);
end;

function BuildUniqueArchiveName(const UsedNames: TStringList; const Proposed: string): string;
var
  BaseName, Ext, Candidate, Key: string;
  Index: Integer;
begin
  BaseName := ChangeFileExt(Proposed, '');
  Ext := ExtractFileExt(Proposed);
  Candidate := Proposed;
  Index := 1;

  repeat
    Key := LowerCase(Candidate);
    if UsedNames.IndexOf(Key) < 0 then
    begin
      UsedNames.Add(Key);
      Exit(Candidate);
    end;
    Candidate := BaseName + '_' + IntToStr(Index) + Ext;
    Inc(Index);
  until False;
end;

function IntToOctal(Value: Int64): string;
begin
  if Value <= 0 then
    Exit('0');

  Result := '';
  while Value > 0 do
  begin
    Result := Char(Ord('0') + (Value mod 8)) + Result;
    Value := Value div 8;
  end;
end;

procedure TarWriteStringField(var Header: TBytes; Offset, FieldLen: Integer; const Value: string);
var
  A: AnsiString;
  I, CopyLen: Integer;
begin
  A := AnsiString(Value);
  CopyLen := Length(A);
  if CopyLen > FieldLen then
    CopyLen := FieldLen;
  for I := 1 to CopyLen do
    Header[Offset + I - 1] := Byte(A[I]);
end;

procedure TarWriteOctalField(var Header: TBytes; Offset, FieldLen: Integer; Value: Int64);
var
  S: string;
  I, StartPos: Integer;
begin
  S := IntToOctal(Value);
  if Length(S) > (FieldLen - 1) then
    S := Copy(S, Length(S) - (FieldLen - 2), MaxInt);

  FillChar(Header[Offset], FieldLen, Ord('0'));
  StartPos := Offset + (FieldLen - 1 - Length(S));
  for I := 1 to Length(S) do
    Header[StartPos + I - 1] := Ord(S[I]);
  Header[Offset + FieldLen - 1] := 0;
end;

procedure TarWriteChecksumField(var Header: TBytes; Checksum: Integer);
var
  S: string;
  I: Integer;
begin
  S := IntToOctal(Checksum);
  while Length(S) < 6 do
    S := '0' + S;
  if Length(S) > 6 then
    S := Copy(S, Length(S) - 5, 6);

  for I := 0 to 5 do
    Header[148 + I] := Ord(S[I + 1]);
  Header[154] := 0;
  Header[155] := Ord(' ');
end;

function TarChecksum(const Header: TBytes): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 511 do
    Inc(Result, Header[I]);
end;

procedure WriteTarEntry(const TarStream: TStream; const FilePath, EntryName: string);
var
  Header, Padding: TBytes;
  FileStream: TFileStream;
  FileSize, PadSize: Int64;
  MTime: Int64;
  I, Checksum: Integer;
  TarName: string;
begin
  FileStream := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyWrite);
  try
    FileSize := FileStream.Size;
    TarName := StringReplace(EntryName, '\', '/', [rfReplaceAll]);

    SetLength(Header, 512);
    FillChar(Header[0], 512, 0);

    TarWriteStringField(Header, 0, 100, TarName);
    TarWriteOctalField(Header, 100, 8, 420);
    TarWriteOctalField(Header, 108, 8, 0);
    TarWriteOctalField(Header, 116, 8, 0);
    TarWriteOctalField(Header, 124, 12, FileSize);

    try
      MTime := DateTimeToUnix(TFile.GetLastWriteTime(FilePath), False);
    except
      MTime := DateTimeToUnix(Now, False);
    end;
    TarWriteOctalField(Header, 136, 12, MTime);

    for I := 148 to 155 do
      Header[I] := Ord(' ');

    Header[156] := Ord('0');
    TarWriteStringField(Header, 257, 6, 'ustar');
    TarWriteStringField(Header, 263, 2, '00');
    TarWriteStringField(Header, 265, 32, 'user');
    TarWriteStringField(Header, 297, 32, 'group');

    Checksum := TarChecksum(Header);
    TarWriteChecksumField(Header, Checksum);

    TarStream.WriteBuffer(Header[0], 512);
    FileStream.Position := 0;
    TarStream.CopyFrom(FileStream, 0);

    PadSize := (512 - (FileSize mod 512)) mod 512;
    if PadSize > 0 then
    begin
      SetLength(Padding, Integer(PadSize));
      FillChar(Padding[0], Length(Padding), 0);
      TarStream.WriteBuffer(Padding[0], Length(Padding));
    end;
  finally
    FileStream.Free;
  end;
end;

procedure CreateTarArchive(const Files: TStrings; const OutputFile: string);
var
  TarStream: TFileStream;
  ZeroBlock: TBytes;
  UsedNames: TStringList;
  I: Integer;
  EntryName: string;
begin
  EnsureParentDirForFile(OutputFile);

  TarStream := TFileStream.Create(OutputFile, fmCreate);
  UsedNames := TStringList.Create;
  try
    UsedNames.CaseSensitive := False;

    for I := 0 to Files.Count - 1 do
    begin
      EntryName := BuildUniqueArchiveName(UsedNames, ExtractFileName(Files[I]));
      WriteTarEntry(TarStream, Files[I], EntryName);
    end;

    SetLength(ZeroBlock, 1024);
    FillChar(ZeroBlock[0], 1024, 0);
    TarStream.WriteBuffer(ZeroBlock[0], 1024);
  finally
    UsedNames.Free;
    TarStream.Free;
  end;
end;

procedure CreateZipArchive(const Files: TStrings; const OutputFile: string);
var
  Zip: TZipFile;
  UsedNames: TStringList;
  I: Integer;
  EntryName: string;
begin
  EnsureParentDirForFile(OutputFile);

  Zip := TZipFile.Create;
  UsedNames := TStringList.Create;
  try
    UsedNames.CaseSensitive := False;
    Zip.Open(OutputFile, zmWrite);
    try
      for I := 0 to Files.Count - 1 do
      begin
        EntryName := BuildUniqueArchiveName(UsedNames, ExtractFileName(Files[I]));
        Zip.Add(Files[I], EntryName);
      end;
    finally
      Zip.Close;
    end;
  finally
    UsedNames.Free;
    Zip.Free;
  end;
end;

function TarReadStringField(const Header: TBytes; Offset, FieldLen: Integer): string;
var
  Count: Integer;
  A: AnsiString;
begin
  Count := 0;
  while (Count < FieldLen) and (Header[Offset + Count] <> 0) do
    Inc(Count);
  SetLength(A, Count);
  if Count > 0 then
    Move(Header[Offset], A[1], Count);
  Result := string(A);
end;

function TarReadOctalField(const Header: TBytes; Offset, FieldLen: Integer): Int64;
var
  I: Integer;
  C: Char;
begin
  Result := 0;
  for I := 0 to FieldLen - 1 do
  begin
    C := Char(Header[Offset + I]);
    if (C >= '0') and (C <= '7') then
      Result := (Result * 8) + (Ord(C) - Ord('0'))
    else if (C = #0) then
      Break
    else if (C = ' ') and (Result = 0) then
      Continue;
  end;
end;

function IsZeroHeader(const Header: TBytes): Boolean;
var
  I: Integer;
begin
  for I := 0 to 511 do
    if Header[I] <> 0 then
      Exit(False);
  Result := True;
end;

procedure SkipStreamBytes(const Stream: TStream; Count: Int64);
begin
  if Count > 0 then
    Stream.Seek(Count, soCurrent);
end;

procedure ExtractTarArchive(const ArchiveFile, OutputDir: string);
const
  BUFFER_SIZE = 64 * 1024;
var
  TarStream: TFileStream;
  Header, Buffer: TBytes;
  Name, TypeFlag, FullPath: string;
  FileSize, Remaining, PadSize: Int64;
  ToRead, ReadCount: Integer;
  OutStream: TFileStream;
begin
  EnsureDirectoryExists(OutputDir);

  TarStream := TFileStream.Create(ArchiveFile, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Header, 512);
    SetLength(Buffer, BUFFER_SIZE);
    while True do
    begin
      if TarStream.Read(Header[0], 512) <> 512 then
        Break;
      if IsZeroHeader(Header) then
        Break;

      Name := TarReadStringField(Header, 0, 100);
      Name := StringReplace(Name, '/', PathDelim, [rfReplaceAll]);
      TypeFlag := Char(Header[156]);
      FileSize := TarReadOctalField(Header, 124, 12);
      FullPath := TPath.Combine(OutputDir, Name);

      if (TypeFlag = '5') then
      begin
        EnsureDirectoryExists(FullPath);
      end
      else if (TypeFlag = '0') or (TypeFlag = #0) then
      begin
        EnsureDirectoryExists(ExtractFilePath(FullPath));
        OutStream := TFileStream.Create(FullPath, fmCreate);
        try
          Remaining := FileSize;
          while Remaining > 0 do
          begin
            ToRead := Integer(MinInt64(BUFFER_SIZE, Remaining));
            ReadCount := TarStream.Read(Buffer[0], ToRead);
            if ReadCount <= 0 then
              RaiseBinError('Unexpected end of TAR archive.', EXIT_IO_ERROR);
            OutStream.WriteBuffer(Buffer[0], ReadCount);
            Dec(Remaining, ReadCount);
          end;
        finally
          OutStream.Free;
        end;
      end
      else
      begin
        SkipStreamBytes(TarStream, FileSize);
      end;

      PadSize := (512 - (FileSize mod 512)) mod 512;
      SkipStreamBytes(TarStream, PadSize);
    end;
  finally
    TarStream.Free;
  end;
end;

procedure ExtractZipArchive(const ArchiveFile, OutputDir: string);
var
  Zip: TZipFile;
begin
  EnsureDirectoryExists(OutputDir);
  Zip := TZipFile.Create;
  try
    Zip.Open(ArchiveFile, zmRead);
    try
      Zip.ExtractAll(OutputDir);
    finally
      Zip.Close;
    end;
  finally
    Zip.Free;
  end;
end;

function DetectArchiveFormat(const ArchiveFile: string): string;
var
  Stream: TFileStream;
  Header: TBytes;
  ReadSize: Integer;
  Ext: string;
begin
  Stream := TFileStream.Create(ArchiveFile, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Header, 512);
    ReadSize := Stream.Read(Header[0], 512);
  finally
    Stream.Free;
  end;

  if (ReadSize >= 2) and (Header[0] = Ord('P')) and (Header[1] = Ord('K')) then
    Exit('zip');

  if (ReadSize >= 262) and
     (Header[257] = Ord('u')) and
     (Header[258] = Ord('s')) and
     (Header[259] = Ord('t')) and
     (Header[260] = Ord('a')) and
     (Header[261] = Ord('r')) then
    Exit('tar');

  Ext := LowerCase(ExtractFileExt(ArchiveFile));
  if Ext = '.zip' then
    Exit('zip');
  if Ext = '.tar' then
    Exit('tar');

  RaiseBinError('Unable to detect archive format for: ' + ArchiveFile, EXIT_INVALID_ARGUMENTS);
  Result := '';
end;

procedure PerformArchive(const Options: TAppOptions);
var
  Files: TStringList;
  UsedOutput, FormatName: string;
  I: Integer;
begin
  FormatName := LowerCase(Options.FormatOption);
  if FormatName = '' then
    FormatName := 'zip';

  Files := TStringList.Create;
  try
    for I := 0 to Options.Inputs.Count - 1 do
      CollectFilesFromSpec(Options.Inputs[I], Files);
    DeduplicateStringList(Files);

    if Files.Count = 0 then
      RaiseBinError('No files found for archiving.', EXIT_IO_ERROR);

    if Options.Output <> '' then
    begin
      if EndsWithPathDelimiter(Options.Output) or TDirectory.Exists(Options.Output) then
        UsedOutput := TPath.Combine(Options.Output, 'archive.' + FormatName)
      else
        UsedOutput := Options.Output;
    end
    else
      UsedOutput := TPath.Combine(TDirectory.GetCurrentDirectory, 'archive.' + FormatName);

    if FormatName = 'zip' then
      CreateZipArchive(Files, UsedOutput)
    else if FormatName = 'tar' then
      CreateTarArchive(Files, UsedOutput)
    else
      RaiseBinError('Unsupported archive format: ' + FormatName, EXIT_INVALID_ARGUMENTS);
  finally
    Files.Free;
  end;

  Writeln('Created ', UpperCase(FormatName), ' archive: ', UsedOutput);
end;

procedure PerformExtract(const Options: TAppOptions);
var
  ArchivePath, OutDir, FormatName: string;
begin
  ArchivePath := Options.Inputs[0];
  if not TFile.Exists(ArchivePath) then
    RaiseBinError('Archive file not found: ' + ArchivePath, EXIT_IO_ERROR);

  if Options.Output <> '' then
    OutDir := Options.Output
  else
    OutDir := TDirectory.GetCurrentDirectory;
  EnsureDirectoryExists(OutDir);

  FormatName := DetectArchiveFormat(ArchivePath);
  if FormatName = 'zip' then
    ExtractZipArchive(ArchivePath, OutDir)
  else if FormatName = 'tar' then
    ExtractTarArchive(ArchivePath, OutDir)
  else
    RaiseBinError('Unsupported archive format: ' + FormatName, EXIT_INVALID_ARGUMENTS);

  Writeln('Extracted ', ArchivePath, ' to ', OutDir);
end;

procedure ExecuteAction(const Options: TAppOptions);
begin
  case Options.Action of
    acHelp:
      PrintHelp;
    acDump:
      PerformDump(Options);
    acSearch:
      PerformSearch(Options);
    acChecksum:
      PerformChecksum(Options);
    acSplit:
      PerformSplit(Options);
    acJoin:
      PerformJoin(Options);
    acArchive:
      PerformArchive(Options);
    acExtract:
      PerformExtract(Options);
  else
    RaiseBinError('No action selected.', EXIT_INVALID_ARGUMENTS);
  end;
end;

procedure RunApp;
var
  Options: TAppOptions;
begin
  Options := TAppOptions.Create;
  try
    ParseArguments(Options);
    ValidateOptions(Options);
    ExecuteAction(Options);
  finally
    Options.Free;
  end;
end;

var
  ExitCode: Integer;
begin
  ExitCode := EXIT_SUCCESS;
  try
    RunApp;
  except
    on E: EBinToolError do
    begin
      WriteErrorLine('Error: ' + E.Message);
      ExitCode := E.Code;
    end;
    on E: Exception do
    begin
      WriteErrorLine('Unhandled error: ' + E.Message);
      ExitCode := EXIT_RUNTIME_ERROR;
    end;
  end;
  Halt(ExitCode);
end.

# ps-format

A read-only Powershell formatter

```console
$ cat greeting.ps1
$n=@{a=1;b='x;y'};function Get-Greeting($who){if($who){"hello $who"}else{'nobody'}};for($i=0;$i -lt 3;$i++){Get-Greeting $i;Start-Sleep 0}

$ ps-format greeting.ps1
$n = @{
    a = 1
    b = 'x;y'
}
function Get-Greeting($who) {
    if ($who) {
        "hello $who"
    } else {
        'nobody'
    }
}
for ($i = 0; $i -lt 3; $i++) {
    Get-Greeting $i
    Start-Sleep 0
}
ps-format: 1 line -> 15 lines; longest is line 12 (30 characters)
```

It changes layout only. It does not decode strings, rename variables or undo
other obfuscation.

## Install

It runs on Linux and macOS, and needs
[PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
and PSScriptAnalyzer:

```bash
pwsh -Command 'Install-Module PSScriptAnalyzer'
install -m 755 ps-format /usr/local/bin/ps-format
```

Windows is not supported: with `-o`, it uses the Unix `test` command to check
that it is not about to overwrite the original.

## Usage

```text
ps-format [options] FILE

  -o, --output PATH  write to PATH instead of stdout
      --force        let -o replace an existing file
      --no-color     no color in a terminal (NO_COLOR does the same)
  -h, --help         show this help
```

`FILE` can be `-` to read from stdin. Line counts and warnings go to stderr.

## Safety

- **The script is never run.** It is parsed with PowerShell's own parser and
  laid out by PSScriptAnalyzer's `Invoke-Formatter`.
- **Scripts that load code while being parsed are refused.** For `using module`,
  `using assembly` and `Import-DscResource`, the parser itself looks up modules
  or assemblies that the script names. The check matches text, so a script that
  only mentions one of these in a string or comment is refused too.
- **Control characters are shown as codes in a terminal,** as are characters
  that reorder text: `<1B>` for escape, `<202E>` for right-to-left override. A
  script can use them to hide code. Output to a file or a pipe keeps the
  original characters.

A flaw in PowerShell's parser or in PSScriptAnalyzer would still be exposed to
the script, so be careful what files you run with this :).

## Tests

`tests/Dockerfile` has PowerShell and the modules, and the commands to run the
tests in it. `tests/corpus.ps1` formats every script under a directory and
checks that only the layout changed.

# Formats every PowerShell script under a directory and checks that only the
# layout changed. The scripts are parsed and never run.
#
#   pwsh tests/corpus.ps1 DIRECTORY [-Limit COUNT] [-Jobs COUNT]
#
# A file passes when its tokens are the same before and after, ignoring line
# breaks, line continuations and all semicolons. Comments are compared apart from
# the code, because in `if ($a) # note` with the brace on the next line, the brace
# moves up in front of the comment. Exits 1 if any file fails.
param(
    [Parameter(Mandatory)][string]$Directory,
    [int]$Limit = [int]::MaxValue,
    [int]$Jobs = [Environment]::ProcessorCount
)

$tool = Join-Path $PSScriptRoot '../ps-format'
# Sorted by a hash of the path, so -Limit takes the same mix on every run and
# not the first directories alphabetically.
$files = Get-ChildItem $Directory -Recurse -File -Include *.ps1, *.psm1 |
    Sort-Object { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetRelativePath($Directory, $_.FullName)))) } |
    Select-Object -First $Limit

$results = $files | ForEach-Object -ThrottleLimit $Jobs -Parallel {
    function Get-Token([string]$Text) {
        $tokens = $null
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
        $kept = $tokens | Where-Object Kind -NotIn 'NewLine', 'LineContinuation', 'Semi', 'EndOfInput'
        $kept = @($kept | Where-Object Kind -NE 'Comment') + @($kept | Where-Object Kind -EQ 'Comment')
        [pscustomobject]@{ Errors = $errors.Count; Tokens = @($kept | ForEach-Object { "$($_.Kind) $($_.Text)" }) }
    }

    $target = [IO.Path]::GetTempFileName()
    try {
        $note = & $using:tool $_.FullName -o $target --force 2>&1 | Out-String
        $result = if ($note -match 'loads code while it is parsed') {
            'refused'
        } elseif ($LASTEXITCODE -ne 0) {
            "failed: $($note.Trim())"
        } else {
            $before = Get-Token ([IO.File]::ReadAllText($_.FullName) -replace '\r\n?', "`n")
            $after = Get-Token ([IO.File]::ReadAllText($target))
            if ($before.Errors) {
                'syntax error in the original'
            } elseif ($after.Errors) {
                'failed: the result does not parse'
            } else {
                $at = 0
                while ($at -lt $before.Tokens.Count -and $before.Tokens[$at] -ceq $after.Tokens[$at]) { $at++ }
                if ($at -eq $before.Tokens.Count -and $at -eq $after.Tokens.Count) {
                    'same'
                } else {
                    "failed: token $at was [$($before.Tokens[$at])] and is now [$($after.Tokens[$at])]"
                }
            }
        }
        [pscustomobject]@{ File = $_.FullName; Result = $result }
    } finally {
        Remove-Item $target
    }
}

$failed = @($results | Where-Object Result -Like 'failed*')
$failed | ForEach-Object { "$($_.File)`n  $($_.Result)" }
$results | Group-Object { $_.Result -replace ':.*' } -NoElement | Sort-Object Count -Descending |
    ForEach-Object { '{0,6:N0}  {1}' -f $_.Count, $_.Name }
exit [int]($failed.Count -gt 0)

BeforeAll {
    $tool = Join-Path $PSScriptRoot '../ps-format'

    # Runs the tool as its own process, the way a user does, because the exit
    # code and the split between stdout and stderr are part of its interface.
    function Invoke-Tool([string[]]$Arguments, [string]$StandardInput) {
        $start = [Diagnostics.ProcessStartInfo]::new($tool)
        foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($start)
        $process.StandardInput.Write($StandardInput)
        $process.StandardInput.Close()
        # Read in the background, so a full stderr pipe cannot block stdout.
        $stderr = $process.StandardError.ReadToEndAsync()
        $stdout = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        [pscustomobject]@{ Out = $stdout; Err = $stderr.Result; Code = $process.ExitCode }
    }

    function New-Script([string]$Name, [string]$Text) {
        $path = Join-Path $TestDrive $Name
        [IO.File]::WriteAllText($path, $Text)
        $path
    }
}

Describe 'layout' {
    It 'puts statements joined with semicolons on their own lines' {
        (Invoke-Tool '-' '$a=1;$b=2;Get-Date').Out | Should -BeExactly "`$a = 1`n`$b = 2`nGet-Date`n"
    }

    It 'keeps the semicolons in a for header' {
        (Invoke-Tool '-' 'for($i=0;$i -lt 3;$i++){$i;$i}').Out |
            Should -BeExactly "for (`$i = 0; `$i -lt 3; `$i++) {`n    `$i`n    `$i`n}`n"
    }

    It 'keeps semicolons inside strings' {
        (Invoke-Tool '-' '$a=''x;y'';$b="p;q"').Out | Should -BeExactly "`$a = 'x;y'`n`$b = `"p;q`"`n"
    }

    It 'puts each hashtable entry on its own line' {
        (Invoke-Tool '-' '$t=@{a=1;b=2}').Out | Should -BeExactly "`$t = @{`n    a = 1`n    b = 2`n}`n"
    }

    It 'accepts <Name> line endings' -ForEach @(
        @{ Name = 'Windows'; Ending = "`r`n" }
        @{ Name = 'mixed'; Ending = "`n`r`n" }
        @{ Name = 'carriage return only'; Ending = "`r" }
    ) {
        $result = Invoke-Tool '-' "`$a=1;`$b=2$Ending`$c=3"
        $result.Code | Should -Be 0
        $result.Out | Should -Not -Match "`r"
        $result.Out | Should -Match '(?m)^\$c = 3$'
    }

    It 'reads UTF-16 with a byte order mark' {
        $path = Join-Path $TestDrive 'utf16.ps1'
        [IO.File]::WriteAllText($path, '$a=1;$b=2', [Text.Encoding]::Unicode)
        (Invoke-Tool $path).Out | Should -BeExactly "`$a = 1`n`$b = 2`n"
    }

    It 'warns about a syntax error and still prints the script' {
        $result = Invoke-Tool '-' '$a=1;if($a){'
        $result.Code | Should -Be 0
        $result.Err | Should -Match 'syntax error'
        $result.Out | Should -Match '\$a = 1'
    }
}

Describe 'safety' {
    It 'does not run the script' {
        $canary = Join-Path $TestDrive 'ran'
        $script = "Set-Content '$canary' 1;`$x=`"`$(Set-Content '$canary' 2)`";[IO.File]::WriteAllText('$canary','3')"

        # Without this, a script that could never write the file would pass.
        & ([scriptblock]::Create($script))
        $canary | Should -Exist
        Remove-Item $canary

        (Invoke-Tool '-' $script).Code | Should -Be 0
        $canary | Should -Not -Exist
    }

    It 'refuses <Name>, which loads code while it is parsed' -ForEach @(
        @{ Name = 'using module'; Text = 'using module ./evil.psm1' }
        @{ Name = 'using assembly'; Text = 'using assembly ./evil.dll' }
        @{ Name = 'using module in other case'; Text = 'UsInG   MoDuLe ./evil.psm1' }
        @{ Name = 'using module split by a comment'; Text = 'using <# x #> module ./evil.psm1' }
        @{ Name = 'using module split by a backtick'; Text = "using ```nmodule ./evil.psm1" }
        @{ Name = 'Import-DscResource'; Text = 'configuration c { Import-DscResource -ModuleName evil }' }
    ) {
        $result = Invoke-Tool '-' $Text
        $result.Code | Should -Be 1
        $result.Out | Should -BeNullOrEmpty
        $result.Err | Should -Match 'loads code while it is parsed'
    }

    It 'shows control and reordering characters from error messages as codes' {
        $result = Invoke-Tool "missing`e[31m`u{202E}.ps1"
        $result.Code | Should -Be 1
        $result.Err | Should -Match '<1B>\[31m<202E>'
        $result.Err | Should -Not -Match "[`e`u{202E}]"
    }

    # `script` gives the tool a terminal. Its options differ on macOS, so this
    # runs on Linux only.
    It 'shows control and reordering characters as codes in a terminal' -Skip:(-not $IsLinux) {
        $path = New-Script 'control.ps1' "`$a='`e]0;title`a`u{202E}'"
        $shown = script -qec "'$tool' --no-color '$path'" /dev/null | Out-String
        $shown | Should -Match "'<1B>\]0;title<07><202E>'"
        $shown | Should -Not -Match "`e\]0;title|`u{202E}"
    }

    It 'leaves control characters alone in redirected output' {
        (Invoke-Tool '-' "`$a='`e[31m'").Out | Should -BeExactly "`$a = '`e[31m'`n"
    }
}

Describe 'output file' {
    BeforeEach {
        $source = New-Script 'source.ps1' '$a=1;$b=2'
        $target = Join-Path $TestDrive 'target.ps1'
        Remove-Item $target -ErrorAction Ignore
    }

    It 'writes the file and nothing to stdout' {
        $result = Invoke-Tool $source, '-o', $target
        $result.Code | Should -Be 0
        $result.Out | Should -BeNullOrEmpty
        [IO.File]::ReadAllText($target) | Should -BeExactly "`$a = 1`n`$b = 2`n"
    }

    It 'replaces an existing file only with --force' {
        Set-Content $target 'keep' -NoNewline
        (Invoke-Tool $source, '-o', $target).Code | Should -Be 1
        [IO.File]::ReadAllText($target) | Should -BeExactly 'keep'
        (Invoke-Tool $source, "--output=$target", '--force').Code | Should -Be 0
        [IO.File]::ReadAllText($target) | Should -BeExactly "`$a = 1`n`$b = 2`n"
    }

    It 'never replaces the original, even with --force and through a <Kind>' -ForEach @(
        @{ Kind = 'SymbolicLink' }
        @{ Kind = 'HardLink' }
    ) {
        New-Item -ItemType $Kind -Path $target -Target $source | Out-Null
        $result = Invoke-Tool $source, '-o', $target, '--force'
        $result.Code | Should -Be 1
        $result.Err | Should -Match 'is the original script'
        [IO.File]::ReadAllText($source) | Should -BeExactly '$a=1;$b=2'
    }
}

Describe 'options' {
    It 'prints help' {
        $result = Invoke-Tool '--help'
        $result.Code | Should -Be 0
        $result.Out | Should -Match '^usage: ps-format'
    }

    It 'exits 2 on <Name>' -ForEach @(
        @{ Name = 'no file'; Arguments = @() }
        @{ Name = 'an unknown option'; Arguments = @('--wat') }
        @{ Name = 'two files'; Arguments = @('a.ps1', 'b.ps1') }
        @{ Name = '-o without a path'; Arguments = @('a.ps1', '-o') }
    ) {
        (Invoke-Tool $Arguments).Code | Should -Be 2
    }

    It 'exits 1 when the file does not exist' {
        (Invoke-Tool (Join-Path $TestDrive 'none.ps1')).Code | Should -Be 1
    }
}

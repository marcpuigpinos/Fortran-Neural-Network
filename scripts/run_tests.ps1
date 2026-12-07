# AI Generated
<#
.SYNOPSIS
    Builds and runs the Fortran-Neural-Network test suite (Windows).

.DESCRIPTION
    Windows counterpart of scripts/run_tests.sh, driven by the `test` target
    of the Makefile. Same contract:
      - fpm discovers and builds the test executables but is NOT allowed to
        run them (fpm swallows failures and reports success);
      - every test is then executed from the repository root, one process per
        test, so a crash or hang cannot hide the other results;
      - each test gets its own timeout (default 300 s, override with the
        TEST_TIMEOUT environment variable);
      - output of failing tests is replayed, results are summarised, and the
        exit code is non-zero if anything failed.

    Tests must be run from the repository root: some read files relative to
    the current directory (testVersion reads ./VERSION).

.PARAMETER ForwardedArgs
    Everything after `--flag` style options is passed through to `fpm test`,
    e.g. -Flag "-std=f2008". Invoke with:
        powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run_tests.ps1 --flag "-std=f2008"
#>

[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ForwardedArgs = @()
)

Set-StrictMode -Version 2.0
# Cmdlets fail fast, but native tools (fpm) write progress and tables to
# stderr; with ErrorActionPreference=Stop PowerShell 5.1 promotes every such
# line to a terminating NativeCommandError. Native failures are detected via
# $LASTEXITCODE instead, so the preference is relaxed around them.
$ErrorActionPreference = 'Stop'

function Invoke-Native {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments = @(),
        # Merge stderr into the returned text instead of letting it reach the
        # console (used for `fpm test --list`, whose table goes to stderr).
        [switch]$MergeStderr
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($MergeStderr) {
            $raw = & $FilePath @Arguments 2>&1
            # stderr lines arrive as ErrorRecord objects; flatten to text.
            return @($raw | ForEach-Object { $_.ToString() })
        }
        & $FilePath @Arguments
        return @()
    } finally {
        $ErrorActionPreference = $previous
    }
}

# --- Locate the repo root (this script lives in <root>/scripts) -------------
$RepoRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $RepoRoot

# --- Per-test timeout -------------------------------------------------------
$TimeoutSeconds = 300
if ($env:TEST_TIMEOUT -and $env:TEST_TIMEOUT -match '^\d+$') {
    $TimeoutSeconds = [int]$env:TEST_TIMEOUT
}
$TimeoutMs = $TimeoutSeconds * 1000

# --- Colour only when stdout is a real terminal -----------------------------
$UseColor = $false
try { $UseColor = -not [Console]::IsOutputRedirected } catch { $UseColor = $false }
if ($env:NO_COLOR) { $UseColor = $false }

$esc = [char]27
$green = '32'
$red = '31'

function Write-Color([string]$Text, [string]$Code) {
    if ($UseColor) { Write-Host "$esc[$Code`m$Text$esc[0m" -NoNewline }
    else { Write-Host $Text -NoNewline }
}

# --- Build the tests without running them -----------------------------------
# --runner true is a no-op runner: fpm links the test executables but never
# executes them, so the exit code reflects the build alone.
Write-Host "Building tests with fpm (arguments: $($ForwardedArgs -join ' ')) ..."
$buildArgs = @('test', '--runner', 'true') + $ForwardedArgs
Invoke-Native fpm @buildArgs
if ($LASTEXITCODE -ne 0) {
    Write-Color 'ERROR: fpm build failed; no tests were run.' $red
    Write-Host ''
    exit 1
}

# --- Discover the test names from fpm ---------------------------------------
# `fpm test --list` prints a " Matched names:" table; the table is two columns
# of test names (not name/type), so every field below the header is a name.
# The table goes to stderr, so capture both streams.
$listArgs = @('test', '--list') + $ForwardedArgs
$listOutput = Invoke-Native fpm @listArgs -MergeStderr
if ($LASTEXITCODE -ne 0) {
    Write-Color 'ERROR: fpm test --list failed.' $red
    Write-Host ''
    exit 1
}

$tests = @()
$inTable = $false
foreach ($line in $listOutput) {
    if ($line -match '^\s*Matched names:') { $inTable = $true; continue }
    if (-not $inTable) { continue }
    foreach ($field in @($line -split '\s+')) {
        if ($field -match '^[A-Za-z][A-Za-z0-9_]*$') { $tests += $field }
    }
}
$tests = @($tests | Sort-Object -Unique)

if ($tests.Count -eq 0) {
    Write-Color 'ERROR: fpm reported no test executables; nothing to run.' $red
    Write-Host ''
    exit 1
}

# --- Locate a freshly built executable for a test ---------------------------
# fpm keeps its output under build/<compiler-id>/test/. Several compiler-id
# directories can exist at once, so pick the most recently written match.
# Windows executables carry a .exe suffix, which the bash version's glob does
# not, hence the separate lookup here.
function Find-TestBinary([string]$Name) {
    $candidates = @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'build') -Recurse -Filter "$Name.exe" -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'test' })
    if ($candidates.Count -eq 0) { return $null }
    return ($candidates | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

# --- Run every test ---------------------------------------------------------
$total = $tests.Count
$failed = @()
$timedOut = @()
$index = 0

foreach ($name in $tests) {
    $index++
    $binary = Find-TestBinary $name
    if (-not $binary) {
        Write-Host ("[{0}/{1}] " -f $index, $total) -NoNewline
        Write-Color "FAIL $name (no test executable found)" $red
        Write-Host ''
        $failed += $name
        continue
    }

    $status = 'pass'
    $exitCode = 0

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $binary
    $psi.WorkingDirectory = $RepoRoot
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        # Read both streams to completion on their own threads first: waiting
        # on a full pipe buffer would deadlock a chatty test.
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutMs)) {
            $status = 'timeout'
            try {
                # Kill the whole tree when the runtime supports it (pwsh 7+).
                $proc.Kill($true)
            } catch {
                try { $proc.Kill() } catch { }
            }
            # Give the stream readers a moment to drain after the kill.
            try { $proc.WaitForExit(5000) | Out-Null } catch { }
        }
        $exitCode = if ($status -eq 'timeout') { 124 } else { $proc.ExitCode }
        $stdout = $outTask.GetAwaiter().GetResult()
        $stderr = $errTask.GetAwaiter().GetResult()
    } catch {
        $status = 'error'
        $exitCode = 127
        $stdout = ''
        $stderr = $_.Exception.Message
    } finally {
        if ($proc) { $proc.Dispose() }
    }

    if ($status -eq 'pass' -and $exitCode -ne 0) { $status = 'fail' }

    if ($status -eq 'pass') {
        Write-Host ("[{0}/{1}] " -f $index, $total) -NoNewline
        Write-Color "PASS $name" $green
        Write-Host ''
    } else {
        $label = if ($status -eq 'timeout') {
            "TIMEOUT $name (exceeded ${TimeoutSeconds}s)"
        } elseif ($status -eq 'error') {
            "FAIL $name (could not start $binary)"
        } else {
            "FAIL $name (exit code $exitCode)"
        }
        Write-Host ("[{0}/{1}] " -f $index, $total) -NoNewline
        Write-Color $label $red
        Write-Host ''
        if ($status -ne 'error') {
            Write-Host '----- captured output -----'
            if ($stdout) { Write-Host $stdout }
            if ($stderr) { Write-Host $stderr }
            Write-Host '---------------------------'
        }
        $failed += $name
        if ($status -eq 'timeout') { $timedOut += $name }
    }
}

# --- Summary ----------------------------------------------------------------
Write-Host ''
if ($failed.Count -eq 0) {
    Write-Color "RESULT: all $total tests passed" $green
    Write-Host ''
    exit 0
}

$summary = "RESULT: $($failed.Count) of $total tests FAILED: $($failed -join ', ')"
if ($timedOut.Count -gt 0) {
    $summary += " (timed out: $($timedOut -join ', '))"
}
Write-Color $summary $red
Write-Host ''
exit 1

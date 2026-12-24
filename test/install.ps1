Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$here = Split-Path $PSScriptRoot
$work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
Set-Content -Encoding ascii "$work/latest" 'v1.0.0'
$server = Start-Process python -ArgumentList "`"$here/test/server.py`"", 18425, "`"$work/latest`"" -PassThru -NoNewWindow
$env:UMPTY_BASE = 'http://127.0.0.1:18425'
$env:UMPTY_BIN = (Join-Path $work "bin dir")
$env:UMPTY_STATE = "$work/state"
$install = "$here/install.ps1"

function Assert-Equal([string] $what, $actual, $expected) {
    if ("$actual" -ne "$expected") { throw "FAIL ${what}: expected '$expected', got '$actual'" }
    Write-Output "ok $what"
}

function Assert-Refused([string] $what, [scriptblock] $block) {
    $refused = $false
    try { & $block | Out-Null } catch { $refused = $true }
    if (-not $refused) { throw "FAIL ${what}: was accepted" }
    Write-Output "ok $what"
}

try {
    foreach ($attempt in 1..50) {
        try { Invoke-WebRequest -UseBasicParsing "$env:UMPTY_BASE/tool/releases/tag/v1" | Out-Null; break } catch { Start-Sleep -Milliseconds 200 }
    }
    Assert-Equal 'installs' (& $install -Name tool) "tool v1.0.0 installed in $env:UMPTY_BIN"
    Assert-Equal 'installs every program' (Get-ChildItem $env:UMPTY_BIN -File).Count 2
    Assert-Equal 'does nothing when up to date' (& $install -Name tool) 'tool v1.0.0 is up to date'
    Set-Content -Encoding ascii "$work/latest" 'v1.1.0'
    $running = Start-Process "$env:UMPTY_BIN/tool.exe" -ArgumentList '/r', 'C:\Windows', 'nothing-has-this-name' -PassThru -WindowStyle Hidden
    Assert-Equal 'updates while running' (& $install -Update) 'tool updated from v1.0.0 to v1.1.0'
    if (-not $running.HasExited) { Stop-Process $running; $running.WaitForExit() }
    Assert-Equal 'removes a program that was dropped' (Test-Path "$env:UMPTY_BIN/tool-extra.exe") $false
    Assert-Equal 'lists' (& $install -List) 'tool v1.1.0'
    Assert-Equal 'goes back to a named version' (& $install -Name 'tool@v1.0.0') 'tool updated from v1.1.0 to v1.0.0'
    Assert-Equal 'cleans up replaced files' (@(Get-ChildItem $env:UMPTY_BIN -Filter '*.old').Count -le 1) $true
    Assert-Refused 'refuses a wrong checksum' { & $install -Name tampered }
    Assert-Equal 'installs nothing after a wrong checksum' (Test-Path "$env:UMPTY_BIN/tampered.exe") $false
    Assert-Refused 'refuses a program without releases' { & $install -Name missing }
    Assert-Equal 'asks again after a refused connection' (& $install -Name silent) "silent v1.1.0 installed in $env:UMPTY_BIN"
    foreach ($file in 'latest release', 'checksums', 'archive') {
        Assert-Refused "takes a 404 for the $file as final" { & $install -Name late }
    }
    Assert-Equal 'installs once each of them is there' (& $install -Name late) "late v1.1.0 installed in $env:UMPTY_BIN"
    & $install -Remove -Name silent, late | Out-Null
    Assert-Refused 'refuses a path as name' { & $install -Name '../tool' }
    Assert-Refused 'refuses a path as version' { & $install -Name 'tool@1.0.0/../../x' }
    Set-Content -Encoding ascii "$env:UMPTY_BIN/foreign.exe" 'mine'
    Assert-Refused 'refuses to overwrite a foreign file' { & $install -Name foreign }
    Set-Content -Encoding ascii "$env:UMPTY_STATE/missing" 'v1.0.0', 'missing.exe'
    $problem = try { & $install -Update | Out-Null; '' } catch { $_.Exception.Message }
    Assert-Equal 'reports a program that cannot be updated' ($problem -like 'missing: *') $true
    Assert-Equal 'reports no other program' (@($problem -split "`n" | Where-Object { $_ -notlike 'missing: *' }) -join '; ') ''
    Assert-Equal 'updates the others all the same' (& $install -List | Where-Object { $_ -like 'tool *' }) 'tool v1.1.0'
    Remove-Item "$env:UMPTY_STATE/missing"
    $first = $env:UMPTY_BIN
    $env:UMPTY_BIN = Join-Path $work "elsewhere"
    Assert-Equal 'moves to a directory that is named' (& $install -Name tool) "tool v1.1.0 installed in $env:UMPTY_BIN"
    Assert-Equal 'leaves the first directory' (Test-Path "$first/tool.exe") $false
    $env:UMPTY_BIN = $first
    Set-Content -Encoding ascii "$work/latest" 'v1.2.0'
    & $install -Update | Out-Null
    Assert-Equal 'updates where it was installed' ((Test-Path "$work/elsewhere/tool.exe") -and -not (Test-Path "$first/tool.exe")) $true
    Remove-Item "$work/elsewhere/tool.exe"
    & $install -Update | Out-Null
    Assert-Equal 'puts back a program that was deleted' (Test-Path "$work/elsewhere/tool.exe") $true
    Assert-Equal 'removes where it was installed' (& $install -Remove -Name tool) 'tool removed'
    Assert-Equal 'leaves the named directory empty' @(Get-ChildItem "$work/elsewhere" -Filter '*.exe').Count 0
    & $install -Name tool | Out-Null
    Set-Content -Encoding ascii "$env:UMPTY_STATE/tool" 'v1.2.0', 'tool.exe'
    Assert-Equal 'understands the older state' (& $install -Name tool) 'tool v1.2.0 is up to date'
    Assert-Equal 'removes' (& $install -Remove -Name tool) 'tool removed'
    Assert-Equal 'updates nothing' (& $install -Update) 'nothing is installed'
    Assert-Equal 'leaves nothing behind' (Test-Path "$env:UMPTY_BIN/tool.exe") $false
} finally {
    Stop-Process $server -ErrorAction SilentlyContinue
}

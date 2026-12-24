param([string] $Cell, [int] $Rounds = 40)
Set-StrictMode -Version Latest
$here = Split-Path $PSScriptRoot
$copy = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory "$copy/test" | Out-Null
$shell = "$($PSVersionTable.PSEdition) $($PSVersionTable.PSVersion)"

Copy-Item "$here/test/install.ps1", "$here/test/server.py" "$copy/test"
$text = Get-Content -Raw "$here/install.ps1"
$old = '            Start-Sleep -Seconds $pause'
if (-not $text.Contains($old)) { throw 'the line to replace is gone' }
Set-Content -Encoding utf8 "$copy/install.ps1" $text.Replace($old, '            Add-Content $env:HUNT_RETRIES "$pause $($problem.GetType().Name): $($problem.Message)"' + "`n" + $old)
$env:HUNT_RETRIES = "$copy/retries"

$bad = 0
$retries = @()
foreach ($round in 1..$Rounds) {
    Set-Content $env:HUNT_RETRIES $null
    $problem = $null
    if ($Cell -eq 'fresh') {
        $out = & (Get-Process -Id $PID).Path -NoProfile -File "$copy/test/install.ps1" 2>&1
        if ($LASTEXITCODE -ne 0) { $problem = (@($out | ForEach-Object { "$_" } | Where-Object { $_ -match 'FAIL|Exception|error' }) -join ' | ') }
    } else {
        try { & "$copy/test/install.ps1" | Out-Null } catch { $problem = $_.Exception.Message }
    }
    $asked = @(Get-Content $env:HUNT_RETRIES | Where-Object { $_ })
    $retries += $asked.Count
    if ($asked.Count -ne 3) { Write-Output "HUNT round ${round}: asked again $($asked.Count) times: $($asked -join ' ; ')" }
    if ($problem) {
        $bad++
        Write-Output "HUNT round ${round}: $problem"
    }
}
$sum = ($retries | Measure-Object -Sum).Sum
Write-Output "HUNT RESULT | $env:RUNNER_OS $env:RUNNER_ARCH | $shell | $Cell | failed $bad of $Rounds | asked again $sum times in all, per round between $(($retries | Measure-Object -Minimum).Minimum) and $(($retries | Measure-Object -Maximum).Maximum), 3 are meant"
Remove-Item -Recurse -Force $copy -ErrorAction SilentlyContinue
exit 0

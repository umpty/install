param(
    [string[]] $Name = @(),
    [switch] $Update,
    [switch] $List,
    [switch] $Remove
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$base = if ($env:UMPTY_BASE) { $env:UMPTY_BASE } else { 'https://github.com/umpty' }
$root = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'umpty'
$bin = if ($env:UMPTY_BIN) { $env:UMPTY_BIN } else { Join-Path $root 'bin' }
$bin = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($bin).TrimEnd('\', '/')
$state = if ($env:UMPTY_STATE) { $env:UMPTY_STATE } else { Join-Path $root 'state' }

function Assert-Name([string] $program) {
    if ($program -cnotmatch '^[a-z][a-z0-9-]*$') { throw "not a program name: $program" }
}

function Invoke-Request([scriptblock] $ask) {
    foreach ($pause in 1, 2, 4, 0) {
        try {
            return & $ask
        } catch {
            # A server that stays silent may answer the next time. What it does answer, such as a 404, is final.
            $problem = $_.Exception
            if ($problem.InnerException -is [Net.WebException]) { $problem = $problem.InnerException }
            $silent = if ($problem -is [Net.WebException]) { -not $problem.Response } else { $problem.GetType().Name -eq 'HttpRequestException' }
            if (-not $silent -or -not $pause) { throw }
            Start-Sleep -Seconds $pause
        }
    }
}

function Get-Latest([string] $program) {
    $address = Invoke-Request {
        $request = [System.Net.WebRequest]::Create("$base/$program/releases/latest")
        $request.UserAgent = 'umpty-install'
        $response = $request.GetResponse()
        try { $response.ResponseUri.AbsolutePath } finally { $response.Close() }
    }
    if ($address -notmatch '/releases/tag/(v[^/]+)$') { throw "found no release of $program" }
    return $Matches[1]
}

function Get-Installed([string] $program) {
    $file = Join-Path $state $program
    if (-not (Test-Path $file)) { return @{ Tag = $null; Place = $null } }
    $tag, $place = (Get-Content -Encoding utf8 $file -TotalCount 1) -split ' ', 2
    return @{ Tag = $tag; Place = $(if ($place) { $place } else { $bin }) }
}

function Get-Programs([string] $program) {
    $file = Join-Path $state $program
    if (-not (Test-Path $file)) { return @() }
    return @(Get-Content -Encoding utf8 $file | Select-Object -Skip 1)
}

function Remove-File([string] $path) {
    if (-not (Test-Path $path)) { return }
    try {
        Remove-Item -Force $path
    } catch {
        Move-Item -Force $path "$path.$([Guid]::NewGuid().ToString('N')).old"
    }
}

function Install-Program([string] $request) {
    $program, $version = $request -split '@', 2
    Assert-Name $program
    $tag = if ($version) { 'v' + $version.TrimStart('v') } else { Get-Latest $program }
    if ($tag -notmatch '^v[0-9A-Za-z][0-9A-Za-z.+-]*$' -or $tag.Contains('..')) { throw "not a version: $tag" }

    $file = Join-Path $state $program
    $installed = Get-Installed $program
    $current = $installed.Tag
    $place = $installed.Place
    $directory = if ($place -and ($Update -or -not $env:UMPTY_BIN)) { $place } else { $bin }
    $gone = @(Get-Programs $program | Where-Object { -not (Test-Path (Join-Path $place $_)) })
    if ($current -eq $tag -and $place -eq $directory -and -not $gone) {
        Write-Output "$program $tag is up to date"
        return
    }

    $release = "$base/$program/releases/download/$tag"
    $work = Join-Path $scratch $program
    New-Item -ItemType Directory -Force $work, $directory, $state | Out-Null
    Invoke-Request { Invoke-WebRequest -UseBasicParsing "$release/checksums.txt" -OutFile "$work/checksums.txt" }

    $sums = @{}
    foreach ($line in Get-Content "$work/checksums.txt") {
        if ($line -match '^([0-9a-f]{64}) [ *](.+)$') { $sums[$Matches[2]] = $Matches[1] }
    }
    $archive = $null
    foreach ($candidate in $architectures) {
        if ($sums.ContainsKey("$program-$tag-windows-$candidate.zip")) {
            $archive = "$program-$tag-windows-$candidate"
            break
        }
    }
    if (-not $archive) { throw "$program $tag has no build for this machine" }
    Invoke-Request { Invoke-WebRequest -UseBasicParsing "$release/$archive.zip" -OutFile "$work/archive.zip" }
    $actual = (Get-FileHash -Algorithm SHA256 "$work/archive.zip").Hash
    if ($actual -ne $sums["$archive.zip"]) { throw "the checksum of $archive.zip does not match" }
    Expand-Archive -Force "$work/archive.zip" "$work/files"

    $files = @(Get-ChildItem "$work/files/$archive" -File | Where-Object { $_.Extension -in '.exe', '.dll' })
    if (-not ($files | Where-Object { $_.Extension -eq '.exe' })) { throw "$archive.zip holds no program" }
    $owned = @(Get-Programs $program)
    foreach ($entry in $files) {
        $target = Join-Path $directory $entry.Name
        if ((Test-Path $target) -and -not ($place -eq $directory -and $entry.Name -in $owned)) {
            throw "$target exists and was not installed by this script"
        }
    }
    $before = if ($current) { $current } else { 'none' }
    Set-Content -Encoding utf8 $file (@("$before $directory") + $files.Name + $owned)
    foreach ($entry in $files) {
        $target = Join-Path $directory $entry.Name
        Copy-Item -Force $entry.FullName "$target.new"
        Remove-File $target
        Move-Item -Force "$target.new" $target
    }
    foreach ($old in $owned) {
        if ($place -ne $directory -or $old -notin $files.Name) { Remove-File (Join-Path $place $old) }
    }
    Set-Content -Encoding utf8 $file (@("$tag $directory") + $files.Name)
    if ($current -and $current -ne 'none' -and $current -ne $tag) {
        Write-Output "$program updated from $current to $tag"
    } else {
        Write-Output "$program $tag installed in $directory"
    }
}

if ($List) {
    if (Test-Path $state) {
        foreach ($entry in Get-ChildItem $state -File) { Write-Output "$($entry.Name) $((Get-Installed $entry.Name).Tag)" }
    }
    return
}
if ($Remove) {
    foreach ($program in $Name) {
        Assert-Name $program
        $file = Join-Path $state $program
        if (-not (Test-Path $file)) { throw "$program is not installed" }
        $place = (Get-Installed $program).Place
        foreach ($entry in Get-Programs $program) { Remove-File (Join-Path $place $entry) }
        Remove-Item -Force $file
        Write-Output "$program removed"
    }
    return
}
if ($Update) {
    $Name = if (Test-Path $state) { @(Get-ChildItem $state -File | ForEach-Object { $_.Name }) } else { @() }
    if (-not $Name) {
        Write-Output 'nothing is installed'
        return
    }
}
if (-not $Name) { throw 'usage: install.ps1 -Name <name>[@<version>][,...] | -Update | -List | -Remove -Name <name>' }

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$machine = (Get-CimInstance Win32_Processor | Select-Object -First 1).Architecture
$architectures = if ($machine -eq 12) { 'aarch64', 'universal', 'x86_64' } else { 'x86_64', 'universal' }
$scratch = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $scratch | Out-Null
try {
    if (Test-Path $bin) {
        Get-ChildItem $bin -Filter '*.old' -File | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $failed = @()
    foreach ($request in $Name) {
        try {
            Install-Program $request
        } catch {
            if (-not $Update) { throw }
            $failed += "${request}: $($_.Exception.Message)"
        }
    }
    if ($failed) { throw ($failed -join "`n") }
} finally {
    Remove-Item -Recurse -Force $scratch
}
if (-not $env:UMPTY_BIN) {
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (($path -split ';') -notcontains $bin) {
        [Environment]::SetEnvironmentVariable('Path', (@($bin) + ($path -split ';' | Where-Object { $_ })) -join ';', 'User')
        Write-Output "Added $bin to your PATH. Open a new terminal to use it."
    }
}

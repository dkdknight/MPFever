# Two games of MPFever on one PC, for a test or for a person to look at a feature (see docs/TESTING.md).
#
# It starts MPFever.exe --autotest with a savegame: the launcher starts a host and a client game, joins them, runs the
# scenarios given, then closes both games. With -KeepOpen the games stay open that many seconds after the scenarios (the
# launcher's "soak" scenario), for a person to look at them.
#
#   tools\two_games.ps1 -Package C:\path\MPFever -Save C:\path\test.sav -Scenario ownertest -KeepOpen 1800 `
#       -Env @{ MPFEVER_COMPANIES = 'separate'; MPFEVER_OWNERGRANT = '4' }
#
# - Package: a folder with MPFever.exe (a release, or launcher\bin\Release with winhttp.dll and the mod next to it).
# - Mod: a mod folder copied into the package first (default: this repository's mod folder).
# - Save: the savegame; it is copied into the game's save folder (SaveDir) under the name zz-two-games and removed at the end.
# - The game folder's winhttp.dll and mpfever_path.txt are saved before and put back at the end (the package installs its own).
# - Only one copy of the game runs per Steam account: a dedicated server or a game on the same account must be stopped first.
param(
    [Parameter(Mandatory = $true)][string]$Package,
    [Parameter(Mandatory = $true)][string]$Save,
    [string]$Mod = (Join-Path $PSScriptRoot '..\mod'),
    [string]$Scenario = 'ownertest',
    [int]$KeepOpen = 0,
    [string]$SaveDir = '',
    [string]$GameDir = '',
    [hashtable]$Env = @{},
    [int]$WaitMinutes = 20
)
$ErrorActionPreference = 'Stop'

function Find-SteamDir {
    foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam') {
        try { $p = (Get-ItemProperty $k -ErrorAction Stop).SteamPath; if (-not $p) { $p = (Get-ItemProperty $k).InstallPath }; if ($p) { return $p } } catch { }
    }
    return 'C:\Program Files (x86)\Steam'
}
$steam = Find-SteamDir
if (-not $GameDir) { $GameDir = Join-Path $steam 'steamapps\common\Transport Fever 3' }
if (-not $SaveDir) {
    $found = Get-ChildItem (Join-Path $steam 'userdata') -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName '3493540\local\save' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $found) { throw "The game's save folder was not found: give -SaveDir" }
    $SaveDir = $found
}
$exe = Join-Path $Package 'MPFever.exe'
if (-not (Test-Path $exe)) { throw "MPFever.exe not found in $Package" }
if (Get-Process | Where-Object { $_.Name -match 'TransportFever3' }) { throw 'A game is running: close it first (one copy per Steam account)' }

# what the package changes in the game folder, saved before
$keep = Join-Path $env:TEMP ('mpfever-two-games-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $keep | Out-Null
foreach ($f in 'winhttp.dll', 'mpfever_path.txt') { $src = Join-Path $GameDir $f; if (Test-Path $src) { Copy-Item $src $keep } }

$saveName = 'zz-two-games'
$savePath = Join-Path $SaveDir ($saveName + '.sav')
try {
    if ($Mod -and (Test-Path $Mod)) {
        Remove-Item (Join-Path $Package 'mod') -Recurse -Force -ErrorAction SilentlyContinue
        Copy-Item $Mod (Join-Path $Package 'mod') -Recurse
    }
    Copy-Item $Save $savePath -Force
    $result = Join-Path $Package 'autotest_result.txt'
    Remove-Item $result -ErrorAction SilentlyContinue
    $scen = $Scenario
    if ($KeepOpen -gt 0) {
        $scen = $Scenario + ',soak'
        $Env['MPFEVER_SOAK_SECONDS'] = [string]$KeepOpen
        if (-not $Env.ContainsKey('MPFEVER_SOAK_SPEED')) { $Env['MPFEVER_SOAK_SPEED'] = '1' }
    }
    $Env['MPFEVER_SCENARIO'] = $scen
    if (-not $Env.ContainsKey('MPFEVER_TOGETHER')) { $Env['MPFEVER_TOGETHER'] = '1' }
    foreach ($k in $Env.Keys) { Set-Item -Path ("Env:" + $k) -Value $Env[$k] }
    Start-Process -FilePath $exe -ArgumentList '--autotest', $saveName -WorkingDirectory $Package -WindowStyle Minimized
    $limit = [Math]::Max($WaitMinutes, [Math]::Ceiling($KeepOpen / 60) + 10)
    $t0 = Get-Date
    while (-not (Test-Path $result) -and ((Get-Date) - $t0).TotalMinutes -lt $limit) { Start-Sleep 10 }
    Start-Sleep 5
    if (Test-Path $result) { Get-Content $result } else { Write-Output "no result within $limit minutes" }
}
finally {
    Get-Process | Where-Object { $_.Name -match 'TransportFever3|MPFever' } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 3
    Remove-Item $savePath -Force -ErrorAction SilentlyContinue
    foreach ($f in 'winhttp.dll', 'mpfever_path.txt') { $b = Join-Path $keep $f; if (Test-Path $b) { Copy-Item $b (Join-Path $GameDir $f) -Force } }
    Remove-Item $keep -Recurse -Force -ErrorAction SilentlyContinue
}

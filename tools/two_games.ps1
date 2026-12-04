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
# - Mod: a mod folder copied into the package first (default: this repository's mod folder). The package's own mod folder is put aside
#   and back at the end, so that a real install is left as it was.
# - Save: the savegame; it is copied into the game's save folder (SaveDir) under the name zz-two-games and removed at the end.
# - The game folder's winhttp.dll and mpfever_path.txt are saved before and put back at the end (the package installs its own); a
#   file that did not exist is removed again.
# - Only one copy of the game runs per Steam account: a dedicated server or a game on the same account must be stopped first.
# - At the end only what this script started is stopped (the launcher and its games, found by their start time): a server, a relay or
#   a session that was already running is left alone. The environment variables it sets are put back in this window.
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

# what the package changes in the game folder and in the package, saved before
$keep = Join-Path $env:TEMP ('mpfever-two-games-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $keep | Out-Null
$gameFiles = 'winhttp.dll', 'mpfever_path.txt'
$had = @{}
foreach ($f in $gameFiles) { $src = Join-Path $GameDir $f; $had[$f] = Test-Path $src; if ($had[$f]) { Copy-Item $src $keep } }
$modTarget = Join-Path $Package 'mod'
$hadMod = $false
$oldEnv = @{}
$started = $null
$t0 = Get-Date

$saveName = 'zz-two-games'
$savePath = Join-Path $SaveDir ($saveName + '.sav')
try {
    if ($Mod -and (Test-Path $Mod)) {
        if (Test-Path $modTarget) { Move-Item $modTarget (Join-Path $keep 'mod'); $hadMod = $true }
        Copy-Item $Mod $modTarget -Recurse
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
    foreach ($k in $Env.Keys) { $oldEnv[$k] = [Environment]::GetEnvironmentVariable($k); Set-Item -Path ("Env:" + $k) -Value $Env[$k] }
    $t0 = Get-Date
    $started = Start-Process -FilePath $exe -ArgumentList '--autotest', $saveName -WorkingDirectory $Package -WindowStyle Minimized -PassThru
    $limit = [Math]::Max($WaitMinutes, [Math]::Ceiling($KeepOpen / 60) + 10)
    while (-not (Test-Path $result) -and ((Get-Date) - $t0).TotalMinutes -lt $limit) { Start-Sleep 10 }
    Start-Sleep 5
    if (Test-Path $result) { Get-Content $result } else { Write-Output "no result within $limit minutes" }
}
finally {
    # only what this script started: the launcher and its tree, and the games and MPFever programs that began after it
    if ($started -and -not $started.HasExited) { try { Stop-Process -Id $started.Id -Force -ErrorAction Stop } catch { } }
    Get-Process | Where-Object { $_.Name -match 'TransportFever3|MPFever' -and $_.StartTime -ge $t0 } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep 3
    foreach ($k in $oldEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $oldEnv[$k]); Set-Item -Path ("Env:" + $k) -Value $oldEnv[$k] -ErrorAction SilentlyContinue }
    Remove-Item $savePath -Force -ErrorAction SilentlyContinue
    $restored = $true
    foreach ($f in $gameFiles) {
        $dst = Join-Path $GameDir $f
        for ($try = 1; $try -le 5; $try++) {
            try {
                if ($had[$f]) { Copy-Item (Join-Path $keep $f) $dst -Force } elseif (Test-Path $dst) { Remove-Item $dst -Force }
                break
            }
            catch {
                if ($try -eq 5) { $restored = $false; Write-Warning "$dst could not be put back ($($_.Exception.Message)); the original is kept in $keep" }
                else { Start-Sleep 3 }
            }
        }
    }
    if ($Mod -and (Test-Path $Mod)) {
        try {
            Remove-Item $modTarget -Recurse -Force -ErrorAction SilentlyContinue
            if ($hadMod) { Move-Item (Join-Path $keep 'mod') $modTarget }
        }
        catch { $restored = $false; Write-Warning "the package's mod folder could not be put back ($($_.Exception.Message)); the original is kept in $keep" }
    }
    if ($restored) { Remove-Item $keep -Recurse -Force -ErrorAction SilentlyContinue }
}

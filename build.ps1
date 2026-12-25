# Usage: ./build.ps1 [build|test]
# Build writes a standalone, unsigned OneClickHotspot.exe to out\ and the repo root, and the
# third-party notices next to it in out\.
param([ValidateSet('build', 'test')] [string]$Task = 'test', [switch]$SkipRustBuild)
$ErrorActionPreference = 'Stop'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_NOLOGO = '1'
$dotnet = Join-Path $PSScriptRoot '.dotnet\dotnet.exe'
if (-not (Test-Path -LiteralPath $dotnet)) {
    $dotnet = 'dotnet'
}

# On GitHub's Windows runners, unpacking packages to the temporary disk takes a fraction of the
# time it takes in the user profile.
if ($env:RUNNER_TEMP -and -not $env:NUGET_PACKAGES) {
    $env:NUGET_PACKAGES = Join-Path $env:RUNNER_TEMP 'nuget'
}

function Start-Beside([string]$Name, [string]$Program, [string]$Arguments) {
    $log = [IO.Path]::GetTempFileName()
    # Given PowerShell 7's module path, Windows PowerShell can't load its own Get-FileHash.
    # Given none, it uses its own.
    $modules = $env:PSModulePath
    $env:PSModulePath = $null
    try {
        $process = Start-Process -FilePath $Program -ArgumentList $Arguments -NoNewWindow -PassThru `
            -RedirectStandardOutput $log
    }
    finally { $env:PSModulePath = $modules }
    $null = $process.Handle # Without this, Windows PowerShell loses the exit code.
    [pscustomobject]@{ Name = $Name; Process = $process; Log = $log }
}

# Waits, shows what each one wrote, and returns the names of those that failed.
function Wait-Beside($Jobs) {
    foreach ($job in $Jobs) {
        $job.Process.WaitForExit()
        Get-Content -LiteralPath $job.Log | Out-Host
        # Something it started may still have the log open. That is no reason to fail.
        Remove-Item -LiteralPath $job.Log -ErrorAction SilentlyContinue
        if ($job.Process.ExitCode -ne 0) { $job.Name }
    }
}

if ($Task -eq 'test') {
    # Neither needs anything from the native build, so both run beside it.
    $beside = @(
        Start-Beside 'Installer checks' 'powershell' "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\tests\InstallerTests.ps1`""
        Start-Beside 'Package restore' $dotnet "restore `"$PSScriptRoot\tests`""
    )
    & powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\native\build.ps1" -Test
    $failed = @(if ($LASTEXITCODE -ne 0) { 'Native core checks' }) + @(Wait-Beside $beside)
    if ($failed) { throw "Failed: $($failed -join ', ')" }

    & $dotnet build "$PSScriptRoot\tests" -c Release --no-restore
    if ($LASTEXITCODE -ne 0) { throw "Test build failed with exit code $LASTEXITCODE" }
    $tests = "$PSScriptRoot\tests\bin\Release\net48\OneClickHotspot.Tests.dll"
    # The layout tests keep one thread busy about as long as all other tests take together.
    $layout = Start-Beside 'Layout tests' $dotnet "test `"$tests`" --filter `"FullyQualifiedName~LayoutTests`""
    # Real hardware checks are opt-in via a separate, explicitly filtered dotnet test.
    & $dotnet test $tests --filter 'FullyQualifiedName!~LayoutTests&FullyQualifiedName!~HardwareTests'
    $failed = @(if ($LASTEXITCODE -ne 0) { 'Other tests' }) + @(Wait-Beside $layout)
    if ($failed) { throw "Failed: $($failed -join ', ')" }
}
else {
    $arguments = @('build', "$PSScriptRoot\src", '-c', 'Release')
    # The test build used unsigned resources. Always recompile after staging signed DLLs.
    if ($SkipRustBuild) { $arguments += @('-p:SkipRustBuild=true', '--no-incremental') }
    & $dotnet @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Build failed with exit code $LASTEXITCODE"
    }
    $exe = Join-Path $PSScriptRoot 'src\bin\Release\net48\OneClickHotspot.exe'
    $out = Join-Path $PSScriptRoot 'out'
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    Copy-Item -LiteralPath $exe -Destination (Join-Path $out 'OneClickHotspot.exe') -Force
    Copy-Item -LiteralPath $exe -Destination (Join-Path $PSScriptRoot 'OneClickHotspot.exe') -Force
    $notices = Join-Path $PSScriptRoot 'docs\THIRD-PARTY-NOTICES.txt'
    Copy-Item -LiteralPath $notices -Destination $out -Force
    Write-Output "Ready: $out\OneClickHotspot.exe"
}

#Requires -RunAsAdministrator
param(
    [string]$Wix = '.\.tools\wix.exe',
    [string]$Util = 'WixToolset.Util.wixext/7.0.1'
)

$ErrorActionPreference = 'Stop'
$serviceName = 'WixRecoveryRollbackRepro'
if (Get-Service $serviceName -ErrorAction SilentlyContinue) {
    throw "The test service already exists: $serviceName"
}

$output = New-Item -ItemType Directory "out-$(Get-Date -Format yyyyMMdd-HHmmss-fff)"
$oldMsi = Join-Path $output.FullName '1.0.0.msi'
$newMsi = Join-Path $output.FullName '2.0.0.msi'
$upgradeLog = Join-Path $output.FullName 'upgrade.log'
Write-Host "MSIs and upgrade log: $($output.FullName)"

function Build-Msi($version, $packagePath) {
    $buildArgs = @(
        'build', '--acceptEula', 'wix7', '-arch', 'x64', '-ext', $Util
        '-d', "Version=$version"
        '-d', "ProductCode=$([guid]::NewGuid())"
        '-d', "PlaceholderExe=$env:SystemRoot\System32\cmd.exe"
        '-o', $packagePath, 'Package.wxs'
    )
    & $Wix @buildArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Could not build version $version."
    }
}

function Invoke-Msi($mode, $packagePath, $extra = '', $expectedExitCode = 0) {
    $commandLine = "$mode `"$packagePath`" /qn /norestart $extra"
    $process = Start-Process msiexec.exe -ArgumentList $commandLine -Wait -PassThru
    if ($process.ExitCode -ne $expectedExitCode) {
        throw "msiexec $mode $packagePath returned $($process.ExitCode), expected $expectedExitCode."
    }
}

function Get-RecoverySettings {
    $settings = & sc.exe qfailure $serviceName
    if ($LASTEXITCODE -ne 0) {
        throw "Could not read recovery settings for $serviceName."
    }
    $settings -join "`n"
}

Build-Msi '1.0.0' $oldMsi
Build-Msi '2.0.0' $newMsi

Invoke-Msi '/i' $oldMsi
try {
    $before = Get-RecoverySettings
    $restartCount = [regex]::Matches($before, 'RESTART -- Delay = 5000 milliseconds').Count
    if ($before -notmatch 'RESET_PERIOD.*:\s+86400\b' -or $restartCount -ne 3) {
        throw "Unexpected initial recovery settings:`n$before"
    }

    # Confirm that the deliberate deferred failure triggered rollback.
    $upgradeOptions = "WIXFAILWHENDEFERRED=1 /l*v `"$upgradeLog`""
    Invoke-Msi '/i' $newMsi -extra $upgradeOptions -expectedExitCode 1603
    $failure = 'CustomAction Wix4FailWhenDeferred_X64 returned actual error code 1603'
    if (-not (Select-String -LiteralPath $upgradeLog -SimpleMatch $failure)) {
        throw "The upgrade failed for a different reason. See $upgradeLog"
    }

    $after = Get-RecoverySettings
    Write-Host "Before the upgrade:`n$before`n`nAfter rollback:`n$after"
    if ($before -cne $after) {
        throw 'Rollback changed the service recovery settings.'
    }
    Write-Host 'PASS: rollback preserved the service recovery settings.'
}
finally {
    Invoke-Msi '/x' $oldMsi
}

# WiX Util loses service recovery settings after a failed upgrade

Version 1.0.0 installs a Windows service and uses `util:ServiceConfig` to set
what Windows should do if the service fails. After a failed upgrade to 2.0.0,
Windows Installer restores the old service registration, but its restart policy
is gone. For a real service, that means a later crash no longer triggers the
configured restarts. This repro uses stock WiX and WiX Util 7.0.1.

## Why the installed MSI matters

The package schedules `RemoveExistingProducts` after `InstallInitialize`, so
removing 1.0.0 is part of the upgrade transaction. If 2.0.0 fails after that
removal, Windows Installer rolls back the transaction and recreates the old
service. The uninstall actions in the installed 1.0.0 MSI never saved the
service's recovery settings, so rollback has nothing to restore for those
settings. Updating the WiX Util extension used to build 2.0.0 alone cannot
change the uninstall actions already in the installed MSI.

## Run it

Open an elevated PowerShell in this directory on an English-language x64
Windows test machine with WiX 7.0.1 on `PATH`. If you need to install WiX,
run `dotnet tool install --global wix --version 7.0.1` with the .NET 8 SDK.

```powershell
wix --acceptEula wix7 extension add WixToolset.Util.wixext/7.0.1
./Repro.ps1
```

To use a specific WiX executable, pass `-Wix C:\path\to\wix.exe`.

The script builds versions 1.0.0 and 2.0.0 from the same `Package.wxs`. It
installs 1.0.0, reads its recovery settings with `sc.exe qfailure`, and starts
the upgrade with `WIXFAILWHENDEFERRED=1`. It checks `upgrade.log` to confirm the
deliberate failure triggered rollback, then queries the restored service.

| Recovery setting | Before upgrade and expected after rollback | Actual after rollback |
| --- | --- | --- |
| Reset period | 86,400 seconds | 0 seconds |
| Recovery actions | Three restarts, each with a 5-second delay | None |

The placeholder service never starts. The script uninstalls the test package
and leaves both MSIs and `upgrade.log` in the printed `out-*` directory.

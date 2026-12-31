# Buduje QndVideoConverter-Setup.exe kompilatorem C# wbudowanym w Windows. Niczego nie trzeba instalować.
param([string]$Version = '1.2.0', [string]$Out = "$PSScriptRoot\..\dist")
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
New-Item -ItemType Directory -Force $Out | Out-Null
$info = Join-Path ([IO.Path]::GetTempPath()) "VideoConverterInfo-$PID.cs"
"using System.Reflection; [assembly: AssemblyVersion(`"$Version`")] [assembly: AssemblyInformationalVersion(`"$Version`")] [assembly: AssemblyTitle(`"Qnd Video Converter Setup`")] [assembly: AssemblyProduct(`"Qnd Video Converter`")] [assembly: AssemblyCompany(`"quendae`")]" |
    Set-Content $info -Encoding UTF8
try {
    & "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /optimize /codepage:65001 `
        "/out:$Out\QndVideoConverter-Setup.exe" "/win32icon:$root\icon.ico" /r:Microsoft.CSharp.dll `
        "/resource:$root\VideoConverter.ps1,VideoConverter.ps1" "/resource:$root\engine.ps1,engine.ps1" "/resource:$root\icon.ico,icon.ico" `
        "$PSScriptRoot\Setup.cs" $info
    if ($LASTEXITCODE) { throw "csc zakończył się kodem $LASTEXITCODE" }
}
finally { Remove-Item $info }
Get-Item "$Out\QndVideoConverter-Setup.exe"

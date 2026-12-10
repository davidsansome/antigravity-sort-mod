<#
.SYNOPSIS
    Builds Antigravity Sorted.exe (Windows equivalent of scripts/build-app.sh)
    and creates a Start Menu shortcut that can be pinned to the Windows taskbar.
#>
param(
    [string]$AntigravityExe = "",
    [string]$NodeExe = "",
    [switch]$NoStartMenu
)

$ErrorActionPreference = "Stop"

$RepoDir = Split-Path -Parent $PSScriptRoot
$BuildDir = Join-Path $RepoDir "build"
$OutExe = Join-Path $RepoDir "Antigravity Sorted.exe"
$IconPath = Join-Path $BuildDir "AppIcon.ico"

if (-not (Test-Path $BuildDir)) {
    New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
}

# Locate Antigravity.exe
if (-not $AntigravityExe) {
    $candidates = @(
        $env:AGY_EXE,
        (Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe"),
        (Join-Path $env:LOCALAPPDATA "Programs\Antigravity\Antigravity.exe"),
        (Join-Path $env:ProgramFiles "Antigravity\Antigravity.exe")
    ) | Where-Object { $_ -and (Test-Path $_) }
    $AntigravityExe = $candidates | Select-Object -First 1
}

if (-not $AntigravityExe -or -not (Test-Path $AntigravityExe)) {
    throw "Could not find Antigravity.exe. Install Antigravity or pass -AntigravityExe <path>."
}

# Locate node.exe
if (-not $NodeExe) {
    $nodeCmd = Get-Command node.exe -ErrorAction SilentlyContinue
    if ($nodeCmd) {
        $NodeExe = $nodeCmd.Source
    } else {
        $nodeCandidates = @(
            (Join-Path $env:ProgramFiles "nodejs\node.exe"),
            (Join-Path ${env:ProgramFiles(x86)} "nodejs\node.exe")
        ) | Where-Object { $_ -and (Test-Path $_) }
        $NodeExe = $nodeCandidates | Select-Object -First 1
    }
}

if (-not $NodeExe -or -not (Test-Path $NodeExe)) {
    throw "Could not find node.exe (Node.js 22+ is required). Install Node.js or pass -NodeExe <path>."
}

# Locate .NET Framework C# compiler (ships with Windows)
$cscCandidates = @(
    "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
    "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"
) | Where-Object { Test-Path $_ }
$CscExe = $cscCandidates | Select-Object -First 1

if (-not $CscExe) {
    throw "Could not find .NET Framework csc.exe."
}

# 1. Generate custom emerald + orange sort-badge .ico
& (Join-Path $PSScriptRoot "make-icon.ps1") -AntigravityExe $AntigravityExe -OutputIco $IconPath

# 2. Emit C# WinExe launcher source
function Escape-CSharpString([string]$s) {
    return $s.Replace('\', '\\').Replace('"', '\"')
}

$csPath = Join-Path $BuildDir "Launcher.cs"
$repoEsc = Escape-CSharpString $RepoDir
$agyEsc  = Escape-CSharpString $AntigravityExe
$nodeEsc = Escape-CSharpString $NodeExe

$launcherSource = @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("Antigravity Sorted")]
[assembly: AssemblyDescription("Launch Antigravity with stable sidebar sorting")]
[assembly: AssemblyProduct("Antigravity Sorted")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

internal static class Program
{
    private const string BakedRepoDir = "$repoEsc";
    private const string BakedAntigravityExe = "$agyEsc";
    private const string BakedNodeExe = "$nodeEsc";

    [STAThread]
    private static int Main(string[] args)
    {
        string cdpPort = Environment.GetEnvironmentVariable("AGY_CDP_PORT");
        if (string.IsNullOrWhiteSpace(cdpPort))
            cdpPort = "9333";

        string modDir = ResolveModDir();
        string injectorPath = Path.Combine(modDir, "injector.mjs");
        if (!File.Exists(injectorPath))
        {
            MessageBox.Show(
                "Could not find injector.mjs in:\n" + modDir,
                "Antigravity Sorted",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }

        string antigravityExe = ResolveAntigravityExe();
        if (string.IsNullOrEmpty(antigravityExe))
        {
            MessageBox.Show(
                "Could not find Antigravity.exe.\nRe-run scripts\\build-windows.ps1 or set AGY_EXE.",
                "Antigravity Sorted",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return 1;
        }

        string nodeExe = ResolveNodeExe();

        // Launch unmodified Antigravity.exe with local CDP enabled
        var argList = new List<string> { "--remote-debugging-port=" + cdpPort };
        if (args != null)
            argList.AddRange(args);

        var agyStart = new ProcessStartInfo
        {
            FileName = antigravityExe,
            Arguments = JoinArgs(argList),
            WorkingDirectory = Path.GetDirectoryName(antigravityExe),
            UseShellExecute = false
        };
        Process.Start(agyStart);

        // Launch background CDP injector completely hidden (single-instance guarded)
        if (!string.IsNullOrEmpty(nodeExe))
        {
            var nodeStart = new ProcessStartInfo
            {
                FileName = nodeExe,
                Arguments = QuoteArg(injectorPath),
                WorkingDirectory = modDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            nodeStart.EnvironmentVariables["AGY_CDP_PORT"] = cdpPort;
            Process.Start(nodeStart);
        }

        return 0;
    }

    private static string ResolveModDir()
    {
        string exeDir = AppDomain.CurrentDomain.BaseDirectory;
        if (!string.IsNullOrEmpty(exeDir) && File.Exists(Path.Combine(exeDir, "injector.mjs")))
            return exeDir;
        return BakedRepoDir;
    }

    private static string ResolveAntigravityExe()
    {
        string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        string[] candidates = new string[]
        {
            Environment.GetEnvironmentVariable("AGY_EXE"),
            BakedAntigravityExe,
            Path.Combine(localAppData, "Programs", "antigravity", "Antigravity.exe"),
            Path.Combine(localAppData, "Programs", "Antigravity", "Antigravity.exe"),
            Path.Combine(programFiles, "Antigravity", "Antigravity.exe")
        };

        foreach (string c in candidates)
        {
            if (!string.IsNullOrWhiteSpace(c) && File.Exists(c))
                return c;
        }
        return null;
    }

    private static string ResolveNodeExe()
    {
        string programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        var candidates = new List<string>
        {
            BakedNodeExe,
            Path.Combine(programFiles, "nodejs", "node.exe")
        };

        string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (string dir in pathEnv.Split(Path.PathSeparator))
        {
            if (!string.IsNullOrWhiteSpace(dir))
            {
                try { candidates.Add(Path.Combine(dir.Trim(), "node.exe")); } catch { }
            }
        }

        foreach (string c in candidates)
        {
            if (!string.IsNullOrWhiteSpace(c) && File.Exists(c))
                return c;
        }
        return null;
    }

    private static string QuoteArg(string arg)
    {
        if (string.IsNullOrEmpty(arg)) return "\"\"";
        if (arg.IndexOfAny(new char[] { ' ', '\t', '"' }) < 0) return arg;
        return "\"" + arg.Replace("\"", "\\\"") + "\"";
    }

    private static string JoinArgs(IEnumerable<string> args)
    {
        var quoted = new List<string>();
        foreach (string a in args)
            quoted.Add(QuoteArg(a));
        return string.Join(" ", quoted);
    }
}
"@

Set-Content -Path $csPath -Value $launcherSource -Encoding UTF8

# 3. Compile native GUI launcher (.exe) with embedded custom icon
& $CscExe /nologo /target:winexe /optimize+ /win32icon:$IconPath /reference:System.Windows.Forms.dll /out:$OutExe $csPath
if ($LASTEXITCODE -ne 0) {
    throw "csc.exe failed with exit code $LASTEXITCODE"
}

Write-Host "Built $OutExe"

# 4. Create Start Menu shortcut for easy search & taskbar pinning
if (-not $NoStartMenu) {
    $startMenuPrograms = [Environment]::GetFolderPath("Programs")
    $shortcutPath = Join-Path $startMenuPrograms "Antigravity Sorted.lnk"
    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($shortcutPath)
    $sc.TargetPath = $OutExe
    $sc.WorkingDirectory = $RepoDir
    $sc.IconLocation = "$OutExe,0"
    $sc.Description = "Launch Antigravity with stable sidebar sorting"
    $sc.Save()
    Write-Host "Created Start Menu shortcut: $shortcutPath"
}

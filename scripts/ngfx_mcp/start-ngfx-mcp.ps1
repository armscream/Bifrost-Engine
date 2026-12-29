<#
.SYNOPSIS
Starts the NVIDIA Nsight Graphics MCP Workflow server for Bifrost Engine.

.DESCRIPTION
The Workflow profile listens on http://127.0.0.1:7661/mcp. This is the profile
Zed connects to: Zed 1.31 supports MCP 2025-11-25/2025-06-18, while the Native
profile requires MCP 2026-07-28 and rejects the standard initialize handshake.

By default the server is protected by a private bearer token created on first
run at:
  %LOCALAPPDATA%\NVIDIA\NgfxMcp\private-auth\workflow.secret

Zed's user settings must send that token in the Authorization header:
  "context_servers": {
    "nsight-graphics-workflow": {
      "url": "http://127.0.0.1:7661/mcp",
      "headers": { "Authorization": "Bearer <token>" },
      "timeout": 180000
    }
  }

Use -AllowUnauthenticated only for local troubleshooting: the listener accepts
connections without a bearer token and ngfx_mutate is unavailable.

GPU Trace needs the NVIDIA driver's profiling permission. If the server process
is not elevated, a trace launch fails with NVPA_STATUS_INSUFFICIENT_PRIVILEGE.
Pass -Elevate to relaunch this script through UAC (Run as administrator); GPU
Capture and artifact inspection work without elevation.

.PARAMETER AllowUnauthenticated
Start the Workflow server with --allow-unauthenticated instead of a token.

.PARAMETER Profile
Server profile: workflow (default, Zed MCP) or native (extended GPU Trace / crash tools).

.PARAMETER Port
TCP port to listen on. Defaults to 7661 for workflow, 7662 for native.

.PARAMETER AuthFile
Override the private token file path.

.PARAMETER PrepareOnly
Create/validate the token file and print the connection details, then exit
without starting the server.

.PARAMETER Stop
Stop the ngfx-mcp.exe process listening on the selected loopback port.

.PARAMETER Elevate
Relaunch through UAC as administrator (needed for GPU Trace / profiling counters).
Stop automatically requests elevation when the running server is elevated.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ngfx_mcp/start-ngfx-mcp.ps1
#>
[CmdletBinding()]
param(
    [ValidateSet('workflow', 'native')]
    [string]$Profile = 'workflow',
    [switch]$AllowUnauthenticated,
    [ValidateRange(0, 65535)]
    [int]$Port = 0,
    [string]$AuthFile,
    [switch]$PrepareOnly,
    [switch]$Stop,
    [switch]$Elevate
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Port -eq 0) {
    $Port = if ($Profile -eq 'native') { 7662 } else { 7661 }
}

function Test-IsElevated {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-SelfElevated([string[]]$ExtraArgs, [bool]$Hidden = $false) {
    $parts = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    foreach ($arg in $ExtraArgs) {
        $parts += $arg
    }
    $argLine = $parts -join ' '
    if ($Hidden) {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -WindowStyle Hidden
    } else {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine
    }
}

function Get-NsightVersion([string]$Name) {
    $text = $Name -replace '^Nsight Graphics\s+', ''
    try {
        return [version]$text
    } catch {
        return [version]'0.0'
    }
}

function Find-NgfxMcp {
    if ($env:NGFX_MCP_EXE) {
        if (Test-Path -LiteralPath $env:NGFX_MCP_EXE -PathType Leaf) {
            return (Resolve-Path -LiteralPath $env:NGFX_MCP_EXE).Path
        }
        throw "NGFX_MCP_EXE is set but does not point to a file: $env:NGFX_MCP_EXE"
    }

    $base = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'NVIDIA Corporation'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) {
        throw "NVIDIA Corporation directory not found: $base"
    }

    $installs = @(Get-ChildItem -LiteralPath $base -Directory -Filter 'Nsight Graphics *' -ErrorAction SilentlyContinue |
        Sort-Object -Property @{ Expression = { Get-NsightVersion $_.Name } } -Descending)
    $variants = @('host\windows-desktop-nomad-x64\ngfx-mcp.exe', 'host\windows-desktop-nomad-t23x-a64\ngfx-mcp.exe')

    foreach ($install in $installs) {
        foreach ($variant in $variants) {
            $candidate = Join-Path $install.FullName $variant
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                return $candidate
            }
        }
    }

    throw "Could not find ngfx-mcp.exe under '$base\Nsight Graphics *'. Install Nsight Graphics or set NGFX_MCP_EXE."
}

function Test-TcpPortOpen([int]$PortNumber) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $PortNumber, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne(250)) {
            return $false
        }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-ListeningPid([int]$PortNumber) {
    $lines = & netstat.exe -ano -p TCP 2>$null
    foreach ($line in $lines) {
        if ($line -match "^\s*TCP\s+127\.0\.0\.1:$PortNumber\s+\S+\s+LISTENING\s+(\d+)\s*$") {
            return [int]$Matches[1]
        }
    }
    return $null
}

function New-PrivateAcl([bool]$IsDirectory) {
    $userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $trustedSids = @(
        $userSid,
        [Security.Principal.SecurityIdentifier]::new('S-1-5-18'),
        [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    )
    $acl = if ($IsDirectory) {
        [Security.AccessControl.DirectorySecurity]::new()
    } else {
        [Security.AccessControl.FileSecurity]::new()
    }
    $acl.SetOwner($userSid)
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sid in $trustedSids) {
        $rule = if ($IsDirectory) {
            [Security.AccessControl.FileSystemAccessRule]::new(
                $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        } else {
            [Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', 'Allow')
        }
        $acl.AddAccessRule($rule)
    }
    return $acl
}

function Ensure-PrivateAuthFile([string]$Path) {
    $directory = Split-Path -Parent $Path
    if (-not $directory) {
        throw "Auth file must include a directory: $Path"
    }

    New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
    if ((Get-Item -LiteralPath $directory).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Refusing to use a reparse-point directory for the MCP token: $directory"
    }
    $directoryInfo = New-Object System.IO.DirectoryInfo($directory)
    $directoryInfo.SetAccessControl((New-PrivateAcl $true))

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $existing = (Get-Content -LiteralPath $Path -Raw -ErrorAction Stop).Trim()
        if ($existing -notmatch '^[0-9a-f]{64}$') {
            throw "Existing token file is not a 64-character lowercase hex token: $Path"
        }
        $fileInfo = New-Object System.IO.FileInfo($Path)
        $fileInfo.SetAccessControl((New-PrivateAcl $false))
        return
    }

    $privateFileAcl = New-PrivateAcl $false
    $tokenBytes = New-Object byte[] 32
    $tokenUtf8 = $null
    $tokenStream = [IO.FileStream]::new(
        $Path, [IO.FileMode]::CreateNew,
        [Security.AccessControl.FileSystemRights]::Write, [IO.FileShare]::None,
        4096, [IO.FileOptions]::None, $privateFileAcl)
    try {
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        try {
            $rng.GetBytes($tokenBytes)
        } finally {
            $rng.Dispose()
        }
        $token = [BitConverter]::ToString($tokenBytes).Replace('-', '').ToLowerInvariant()
        $tokenUtf8 = [Text.UTF8Encoding]::new($false).GetBytes($token)
        $tokenStream.Write($tokenUtf8, 0, $tokenUtf8.Length)
        $tokenStream.Flush()
    } finally {
        $tokenStream.Dispose()
        [Array]::Clear($tokenBytes, 0, $tokenBytes.Length)
        if ($null -ne $tokenUtf8) {
            [Array]::Clear($tokenUtf8, 0, $tokenUtf8.Length)
        }
        Remove-Variable token, tokenUtf8 -ErrorAction SilentlyContinue
    }
}

if ($Profile -eq 'workflow') {
    if (-not $AuthFile) {
        if (-not $env:LOCALAPPDATA) {
            throw 'LOCALAPPDATA is not set; pass -AuthFile explicitly.'
        }
        $AuthFile = Join-Path $env:LOCALAPPDATA 'NVIDIA\NgfxMcp\private-auth\workflow.secret'
    } elseif (-not [System.IO.Path]::IsPathRooted($AuthFile)) {
        $AuthFile = Join-Path (Get-Location).Path $AuthFile
    }
}

if ($Elevate -and -not (Test-IsElevated)) {
    $extraArgs = @('-Profile', $Profile)
    if ($AllowUnauthenticated -and $Profile -eq 'workflow') {
        $extraArgs += '-AllowUnauthenticated'
    }
    $extraArgs += @('-Port', "$Port")
    if ($Profile -eq 'workflow' -and $AuthFile) {
        $extraArgs += @('-AuthFile', ('"' + $AuthFile + '"'))
    }
    if ($PrepareOnly) {
        $extraArgs += '-PrepareOnly'
    }
    if ($Stop) {
        $extraArgs += '-Stop'
    }
    Invoke-SelfElevated $extraArgs ($Stop -or $PrepareOnly)
    exit 0
}

if ($Stop) {
    $listeningPid = Get-ListeningPid $Port
    if (-not $listeningPid) {
        Write-Host "Nothing is listening on 127.0.0.1:$Port."
        exit 0
    }
    $process = Get-Process -Id $listeningPid -ErrorAction SilentlyContinue
    if (-not $process) {
        Write-Host "PID $listeningPid is no longer running."
        exit 0
    }
    if ($process.ProcessName -notlike 'ngfx-mcp*') {
        throw "Port $Port is owned by $($process.ProcessName) (PID $listeningPid), not ngfx-mcp; refusing to stop it."
    }
    try {
        Stop-Process -Id $listeningPid -Force -ErrorAction Stop
    } catch {
        if (-not (Test-IsElevated)) {
            Write-Host 'The server is running elevated; requesting elevation to stop it...'
            Invoke-SelfElevated @('-Profile', $Profile, '-Stop', '-Port', "$Port") $true
            exit 0
        }
        throw
    }
    Write-Host "Stopped Nsight Graphics MCP server (PID $listeningPid)."
    exit 0
}

$ngfx = Find-NgfxMcp
$endpoint = "http://127.0.0.1:$Port/mcp"

if ($PrepareOnly) {
    if ($AllowUnauthenticated -and $Profile -eq 'workflow') {
        throw '-PrepareOnly cannot be combined with -AllowUnauthenticated.'
    }
    Write-Host "Nsight Graphics MCP executable: $ngfx"
    Write-Host "Profile: $Profile"
    if ($Profile -eq 'workflow') {
        Ensure-PrivateAuthFile $AuthFile
        Write-Host "Auth token file: $AuthFile"
    }
    Write-Host "Endpoint: $endpoint"
    if ($Profile -eq 'workflow') {
        Write-Host 'Zed user settings entry:'
        Write-Host '  "context_servers": {'
        Write-Host '    "nsight-graphics-workflow": {'
        Write-Host "      `"url`": `"$endpoint`","
        Write-Host '      "headers": { "Authorization": "Bearer <token from the file above>" },'
        Write-Host '      "timeout": 180000'
        Write-Host '    }'
        Write-Host '  }'
    }
    exit 0
}

if (Test-TcpPortOpen $Port) {
    $existingPid = Get-ListeningPid $Port
    Write-Host "Something is already listening on http://127.0.0.1:$Port (PID $existingPid). Not starting a second server."
    Write-Host 'If it is the Nsight Graphics MCP server, use -Stop or the Stop task to replace it.'
    exit 0
}

$serverArgs = @('--profile', $Profile, '--transport', 'http', '--port', "$Port")
if ($Profile -eq 'workflow') {
    if ($AllowUnauthenticated) {
        Write-Warning 'Starting Nsight Graphics MCP without bearer authentication on 127.0.0.1. ngfx_mutate will be unavailable.'
        $serverArgs += '--allow-unauthenticated'
    } else {
        Ensure-PrivateAuthFile $AuthFile
        $serverArgs += @('--auth-token-file', $AuthFile)
        Write-Host "Auth token file: $AuthFile"
    }
}

Write-Host "Executable: $ngfx"
Write-Host "Profile: $Profile"
Write-Host "MCP endpoint: $endpoint"
Write-Host 'Press Ctrl+C to stop the server.'

& $ngfx @serverArgs
exit $LASTEXITCODE

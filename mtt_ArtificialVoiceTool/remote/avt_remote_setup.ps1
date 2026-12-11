# Setup of the mtt_ArtificialVoiceTool remote engine on a Windows PC with an NVIDIA GPU.
#
# Run AVT_Remote_Setup.bat (same folder): it asks for administrator rights.
# Safe to run again: it keeps the token and the WireGuard keys, and updates the rest
# (run it again to add the Mac's WireGuard key, or after updating the script).
#
# What it does, everything under C:\ProgramData\mtt_ArtificialVoiceTool:
#   1. uv (Python manager), Python 3.12, Applio 3.6.3 with PyTorch CUDA 12.8 (RTX 50 series OK),
#      Qwen3-TTS and VoxCPM2 (separate environments, PyTorch CUDA 12.8 and weights).
#      Optional: -SeedVC adds Seed-VC; -OpenVoice adds OpenVoice V2 (CUDA 12.8).
#   2. the remote engine (backend\avt_server.py + avt_worker.py), started at every Windows
#      start by a scheduled task (as SYSTEM: it runs with nobody logged in, e.g. after Wake-on-LAN)
#   3. WireGuard (optional, asked at the start: only to reach the PC from outside its
#      network): installs it (winget), makes the PC's keys and the tunnel "avt"
#      (10.77.0.1, UDP 51820) as a service that starts with Windows
#   4. firewall: TCP 8642 (the engine) only from the local network (and from the
#      WireGuard network 10.77.0.0/24, with UDP 51820 open, when WireGuard is on)
#   5. writes setup_summary.txt with what the Mac needs (WireGuard peer block, token,
#      addresses) and opens it

param([string]$MacPublicKey = "", [string]$WireGuard = "", [switch]$SeedVC, [switch]$OpenVoice)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest is much faster without it
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($MacPublicKey) { $argList += " -MacPublicKey `"$MacPublicKey`"" }
    if ($WireGuard) { $argList += " -WireGuard $WireGuard" }
    if ($SeedVC) { $argList += " -SeedVC" }
    if ($OpenVoice) { $argList += " -OpenVoice" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

$AppliTag   = "3.6.3"   # must match APPLIO_TAG in the Lua script and in backend/avt_install.sh
$Port       = 8642
$WgPort     = 51820
$WgPcIp     = "10.77.0.1"
$WgMacIp    = "10.77.0.2"
$WgNet      = "10.77.0.0/24"
$TaskName   = "mtt_ArtificialVoiceTool remote engine"
$Tunnel     = "avt"

$Here    = Split-Path -Parent $PSCommandPath
$Backend = Join-Path (Split-Path -Parent $Here) "backend"
$Data    = Join-Path $env:ProgramData "mtt_ArtificialVoiceTool"
New-Item -ItemType Directory -Force -Path $Data | Out-Null
Start-Transcript -Path (Join-Path $Data "setup.log") -Append | Out-Null

function Step($text) { Write-Host ""; Write-Host "== $text" -ForegroundColor Cyan }
function Fail($text) {
    Write-Host ""; Write-Host "SETUP FAILED: $text" -ForegroundColor Red
    Write-Host "Log: $(Join-Path $Data 'setup.log')"
    # Put back the engine that was running before (when the setup ran before).
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Start-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    }
    Stop-Transcript | Out-Null
    Read-Host "Press Enter to close"
    exit 1
}
# Runs a native program; stops the setup when it fails.
function Run($exe, [string[]]$arguments, $what) {
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { Fail "$what (exit $LASTEXITCODE)" }
}
# Only Administrators and SYSTEM may read a file (private key, token) or a folder
# (-Dir: also what is created in it later).
function Protect($path, [switch]$Dir) {
    $rights = if ($Dir) { "(OI)(CI)F" } else { "F" }
    icacls $path /inheritance:r /grant:r "*S-1-5-32-544:$rights" "*S-1-5-18:$rights" | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail "cannot restrict access to $path" }
}

foreach ($f in "avt_worker.py", "avt_server.py") {
    if (-not (Test-Path (Join-Path $Backend $f))) { Fail "backend\$f not found next to this folder: copy the whole mtt_ArtificialVoiceTool folder" }
}

$seedInstaller = Join-Path $Here "avt_seedvc_install.ps1"
$seedAdapter = Join-Path $Backend "avt_seedvc.py"
if ($SeedVC -and (-not (Test-Path $seedInstaller -PathType Leaf) -or -not (Test-Path $seedAdapter -PathType Leaf))) {
    Fail "-SeedVC needs remote\avt_seedvc_install.ps1 and backend\avt_seedvc.py: copy the whole mtt_ArtificialVoiceTool folder"
}

$openVoiceInstaller = Join-Path $Backend "avt_openvoice_setup.py"
if ($OpenVoice -and -not (Test-Path $openVoiceInstaller -PathType Leaf)) {
    Fail "-OpenVoice needs backend\avt_openvoice_setup.py: copy the whole mtt_ArtificialVoiceTool folder"
}

# WireGuard only to reach this PC from outside its network (e.g. the home PC from
# the studio). Asked now, so the rest runs unattended. Default: yes when this PC
# already has the tunnel (a setup run before), else no.
$hadTunnel = [bool](Get-Service -Name "WireGuardTunnel`$$Tunnel" -ErrorAction SilentlyContinue)
if ($WireGuard -notin @("yes", "no")) {
    $def = if ($hadTunnel) { "Y/n" } else { "y/N" }
    Write-Host ""
    Write-Host "Reach this PC from outside its network (WireGuard)? Not needed when the Mac is on the same network." -ForegroundColor Yellow
    $a = (Read-Host "WireGuard [$def]").Trim().ToLower()
    $WireGuard = if ($a -eq "") { if ($hadTunnel) { "yes" } else { "no" } } elseif ($a -like "y*" -or $a -like "s*") { "yes" } else { "no" }
}
$UseWg = $WireGuard -eq "yes"

# A running engine (from an earlier setup) holds the environments' python.exe:
# stop it and any job it started; it starts again at the end.
if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Step "Stopping the running engine"
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
}
$dataPrefix = $Data.TrimEnd("\") + "\"
Get-CimInstance Win32_Process -Filter "Name = 'python.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($dataPrefix, [StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 2

# --- 1. uv, Python, Applio ------------------------------------------------------
Step "uv"
$env:UV_CACHE_DIR = Join-Path $Data "cache\uv"
$env:UV_PYTHON_INSTALL_DIR = Join-Path $Data "python"
$env:UV_HTTP_TIMEOUT = "300"
$env:HF_HOME = Join-Path $Data "hf"
$uv = @((Join-Path $Data "uv\uv.exe"), (Join-Path $Data "uv\bin\uv.exe")) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $uv) {
    $env:UV_INSTALL_DIR = Join-Path $Data "uv"
    $env:UV_NO_MODIFY_PATH = "1"
    Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression
    $uv = @((Join-Path $Data "uv\uv.exe"), (Join-Path $Data "uv\bin\uv.exe")) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $uv) { Fail "uv could not be installed" }
Run $uv @("--version") "uv"

Step "Applio $AppliTag"
$applio = Join-Path $Data "applio\Applio-$AppliTag"
if (-not (Test-Path (Join-Path $applio "core.py"))) {
    New-Item -ItemType Directory -Force -Path (Join-Path $Data "applio") | Out-Null
    $zip = Join-Path $Data "applio\applio-$AppliTag.zip"
    Invoke-WebRequest "https://github.com/IAHispano/Applio/archive/refs/tags/$AppliTag.zip" -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath (Join-Path $Data "applio") -Force
    Remove-Item $zip
}
if (-not (Test-Path (Join-Path $applio "core.py"))) { Fail "Applio's core.py not found in $applio" }

Step "Python 3.12 environment and Applio's packages (PyTorch CUDA 12.8: a few GB, takes a while)"
$envDir = Join-Path $Data "envs\rvc"
$py = Join-Path $envDir "Scripts\python.exe"
Run $uv @("venv", "--seed", "--allow-existing", "--python", "3.12", $envDir) "creating the environment"
$req = Join-Path $applio "requirements-engine.txt"
if (-not (Test-Path $req)) { $req = Join-Path $applio "requirements.txt" }
Run $uv @("pip", "install", "--python", $py, "-r", $req,
          "--extra-index-url", "https://download.pytorch.org/whl/cu128",
          "--index-strategy", "unsafe-best-match") "installing Applio's packages"

Step "Applio base models (rmvpe, fcpe, contentvec)"
Push-Location $applio
Run $py @("-c", "from rvc.lib.tools.prerequisites_download import prequisites_download_pipeline as p; p(pretraineds_hifigan=False, models=True, exe=False)") "base model download"
Pop-Location

Step "Qwen3-TTS environment (PyTorch CUDA 12.8)"
$qwenDir = Join-Path $Data "envs\qwen3"
$pyQwen = Join-Path $qwenDir "Scripts\python.exe"
Run $uv @("venv", "--seed", "--allow-existing", "--python", "3.12", $qwenDir) "creating the Qwen3-TTS environment"
Run $uv @("pip", "install", "--python", $pyQwen, "torch==2.8.*", "torchaudio==2.8.*", "qwen-tts==0.1.1", "soundfile", "hf_xet",
          "--extra-index-url", "https://download.pytorch.org/whl/cu128",
          "--index-strategy", "unsafe-best-match") "installing Qwen3-TTS"

# The models are fetched here, in this (user) session: the engine runs as SYSTEM,
# whose network may differ (proxy, filters) and stall a first-use download.
Step "Qwen3-TTS models (about 13 GB the first time; models already there are skipped)"
foreach ($m in "Qwen/Qwen3-TTS-12Hz-1.7B-Base", "Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice",
               "Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign") {
    Write-Host $m
    Run $pyQwen @("-c", "from huggingface_hub import snapshot_download as d; d('$m')") "downloading $m"
}

Step "VoxCPM2 environment (PyTorch CUDA 12.8)"
$voxDir = Join-Path $Data "envs\voxcpm2"
$pyVox = Join-Path $voxDir "Scripts\python.exe"
$voxMarker = Join-Path $voxDir ".avt_ok"
if (Test-Path $voxMarker) { Remove-Item $voxMarker }
Run $uv @("venv", "--seed", "--allow-existing", "--python", "3.12", $voxDir) "creating the VoxCPM2 environment"
Run $uv @("pip", "install", "--python", $pyVox, "torch==2.8.*", "torchaudio==2.8.*", "torchcodec==0.7.0", "voxcpm==2.0.3", "transformers<5", "hf_xet",
          "--extra-index-url", "https://download.pytorch.org/whl/cu128",
          "--index-strategy", "unsafe-best-match") "installing VoxCPM2"
$sourceWorker = Join-Path $Backend "avt_worker.py"
Run $pyVox @($sourceWorker, "--check", "voxcpm2") "the VoxCPM2 engine check"
Step "VoxCPM2 model (first setup only; shared cache for the SYSTEM service)"
Run $pyVox @($sourceWorker, "--fetch", "voxcpm2") "downloading VoxCPM2"
[IO.File]::WriteAllText($voxMarker, (Get-Date -Format o))

$openVoiceDir = Join-Path $Data "envs\openvoice"
$pyOpenVoice = Join-Path $openVoiceDir "Scripts\python.exe"
$openVoiceMarker = Join-Path $openVoiceDir ".avt_ok"
if ($OpenVoice) {
    Step "OpenVoice V2 environment (Python 3.10, CUDA 12.8 / sm_120; reserve 4 GB of free VRAM)"
    if (Test-Path $openVoiceMarker) { Remove-Item $openVoiceMarker }
    Run $uv @("venv", "--seed", "--allow-existing", "--python", "3.10", $openVoiceDir) "creating the OpenVoice Python 3.10 environment"
    Run $pyOpenVoice @($openVoiceInstaller, $uv, "--cuda") "installing OpenVoice CUDA dependencies"
    Run $pyOpenVoice @($sourceWorker, "--fetch", "openvoice") "downloading OpenVoice model assets"
    Run $pyOpenVoice @($sourceWorker, "--check", "openvoice") "the OpenVoice engine check (dependencies, model assets and device)"
    [IO.File]::WriteAllText($openVoiceMarker, (Get-Date -Format o))
}

# Applio's base models for training (also fetched by a training when missing,
# but from the engine's SYSTEM session, which may not reach the network as well).
Step "RVC training base models (32, 40, 48 kHz)"
$pre = Join-Path $applio "rvc\models\pretraineds\hifi-gan"
New-Item -ItemType Directory -Force -Path $pre | Out-Null
foreach ($f in "f0G32k.pth", "f0D32k.pth", "f0G40k.pth", "f0D40k.pth", "f0G48k.pth", "f0D48k.pth") {
    $dest = Join-Path $pre $f
    if (-not (Test-Path $dest)) {
        Write-Host $f
        try {
            Invoke-WebRequest "https://huggingface.co/IAHispano/Applio/resolve/main/Resources/pretrained_v2/$f" `
                -OutFile "$dest.part" -UseBasicParsing
            Move-Item -Force "$dest.part" $dest
        } catch { Fail "downloading $f : $($_.Exception.Message)" }
    }
}

# --- 2. the engine ----------------------------------------------------------------
Step "Remote engine"
$server = Join-Path $Data "server"
New-Item -ItemType Directory -Force -Path $server | Out-Null
Copy-Item (Join-Path $Backend "avt_worker.py") $server -Force
Copy-Item (Join-Path $Backend "avt_server.py") $server -Force
if (Test-Path $seedAdapter -PathType Leaf) { Copy-Item $seedAdapter $server -Force }
if (Test-Path $openVoiceInstaller -PathType Leaf) { Copy-Item $openVoiceInstaller $server -Force }
if ($SeedVC) {
    Step "Seed-VC (separate installer)"
    Run powershell.exe @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $seedInstaller,
                         "-Data", $Data, "-Backend", $server) "installing Seed-VC"
}
$env:AVT_APPLIO_DIR = $applio
Run $py @((Join-Path $server "avt_worker.py"), "--check", "rvc") "the RVC engine check"
Run $pyQwen @((Join-Path $server "avt_worker.py"), "--check", "qwen3") "the Qwen3-TTS engine check"

$cfgPath = Join-Path $Data "server.json"
$token = ""
if (Test-Path $cfgPath) { $token = (Get-Content $cfgPath -Raw | ConvertFrom-Json).token }
if (-not $token) {
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $token = ([Convert]::ToBase64String($bytes)).Replace("+", "-").Replace("/", "_").TrimEnd("=")
}
$cfg = [ordered]@{
    port = $Port; token = $token; data_dir = $Data; applio_dir = $applio
    python = $py; worker = (Join-Path $server "avt_worker.py")
    envs = [ordered]@{ rvc = $py; qwen3 = $pyQwen; voxcpm2 = $pyVox }
}
# A normal rerun does not install OpenVoice or discard a previously checked environment.
if ((Test-Path $pyOpenVoice -PathType Leaf) -and (Test-Path $openVoiceMarker -PathType Leaf)) {
    $cfg.envs["openvoice"] = $pyOpenVoice
}
# UTF-8 without BOM (Python's json reads it as is).
[IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
Protect $cfgPath

Step "Start at every Windows start (scheduled task, as SYSTEM)"
$action = New-ScheduledTaskAction -Execute $py -Argument "-u `"$(Join-Path $server 'avt_server.py')`" --config `"$cfgPath`"" -WorkingDirectory $server
$trigger = New-ScheduledTaskTrigger -AtStartup
$taskUser = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $taskUser -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName

# --- 3. WireGuard ------------------------------------------------------------------
$pub = ""
if ($UseWg) {
    Step "WireGuard"
    $wgDir = Join-Path $env:ProgramFiles "WireGuard"
    $wgExe = Join-Path $wgDir "wireguard.exe"
    $wgCli = Join-Path $wgDir "wg.exe"
    if (-not (Test-Path $wgExe)) {
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Fail "winget is missing: install WireGuard from wireguard.com/install, then run this setup again" }
        Run winget @("install", "--id", "WireGuard.WireGuard", "-e", "--silent", "--accept-package-agreements", "--accept-source-agreements") "WireGuard installation"
    }
    if (-not (Test-Path $wgCli)) { Fail "WireGuard is not where expected ($wgDir)" }

    $wgData = Join-Path $Data "wireguard"
    New-Item -ItemType Directory -Force -Path $wgData | Out-Null
    Protect $wgData -Dir
    $keyFile = Join-Path $wgData "pc.key"
    if (-not (Test-Path $keyFile)) {
        $priv = (& $wgCli genkey).Trim()
        [IO.File]::WriteAllText($keyFile, $priv)
    }
    $priv = (Get-Content $keyFile -Raw).Trim()
    $pub = ($priv | & $wgCli pubkey).Trim()

    $macKeyFile = Join-Path $wgData "mac.pub"
    if (-not $MacPublicKey -and (Test-Path $macKeyFile)) { $MacPublicKey = (Get-Content $macKeyFile -Raw).Trim() }
    if (-not $MacPublicKey) {
        Write-Host ""
        Write-Host "Public key of the Mac (WireGuard app on the Mac > Add empty tunnel: the 'Public key' line)." -ForegroundColor Yellow
        $MacPublicKey = (Read-Host "Paste it here, or press Enter to add it later by running this setup again").Trim()
    }
    if ($MacPublicKey -and $MacPublicKey -notmatch '^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$') { Fail "that does not look like a WireGuard public key: $MacPublicKey" }
    if ($MacPublicKey) { [IO.File]::WriteAllText($macKeyFile, $MacPublicKey) }

    $conf = @("[Interface]", "PrivateKey = $priv", "Address = $WgPcIp/24", "ListenPort = $WgPort")
    if ($MacPublicKey) { $conf += @("", "[Peer]", "# Mac", "PublicKey = $MacPublicKey", "AllowedIPs = $WgMacIp/32") }
    $confPath = Join-Path $wgData "$Tunnel.conf"
    [IO.File]::WriteAllText($confPath, ($conf -join "`r`n") + "`r`n")
    Protect $confPath
    if (Get-Service -Name "WireGuardTunnel`$$Tunnel" -ErrorAction SilentlyContinue) {
        & $wgExe /uninstalltunnelservice $Tunnel | Out-Null
        Start-Sleep -Seconds 2
    }
    Run $wgExe @("/installtunnelservice", $confPath) "WireGuard tunnel service"
}

# --- 4. firewall -------------------------------------------------------------------
Step "Firewall"
foreach ($n in "AVT WireGuard", "AVT remote engine") { Remove-NetFirewallRule -DisplayName $n -ErrorAction SilentlyContinue }
$from = @("LocalSubnet")
if ($UseWg) {
    New-NetFirewallRule -DisplayName "AVT WireGuard" -Direction Inbound -Protocol UDP -LocalPort $WgPort -Action Allow -Profile Any | Out-Null
    $from += $WgNet
}
New-NetFirewallRule -DisplayName "AVT remote engine" -Direction Inbound -Protocol TCP -LocalPort $Port `
    -RemoteAddress $from -Action Allow -Profile Any | Out-Null

# --- 5. summary --------------------------------------------------------------------
Step "Summary"
$lan = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq "Up" } |
    ForEach-Object { $_.IPv4Address.IPAddress } | Select-Object -First 1
$publicIp = ""
if ($UseWg) {
    try { $publicIp = (Invoke-RestMethod "https://api.ipify.org" -TimeoutSec 10).Trim() } catch { $publicIp = "<your public IP>" }
}
Start-Sleep -Seconds 3
$engineUp = $false
try {
    $r = Invoke-WebRequest "http://127.0.0.1:$Port/status" -Headers @{ "X-AVT-Token" = $token } -UseBasicParsing -TimeoutSec 5
    $engineUp = $r.StatusCode -eq 200
} catch { }

$summary = @"
mtt_ArtificialVoiceTool remote engine - setup of $(Get-Date -Format "yyyy-MM-dd HH:mm")

REAPER script (Backend > Remote PC, a profile for this PC):
  Network address:    $lan
  WireGuard address:  $(if ($UseWg) { $WgPcIp } else { "(none: leave it empty)" })
  Port:               $Port
  Token:              $token
  Engine answering:   $(if ($engineUp) { "yes" } else { "NOT YET (see $Data\setup.log; the task may still be starting)" })
"@
if ($UseWg) {
    $summary += @"

WireGuard on the Mac (tunnel "home-pc"), [Peer] section:
  [Peer]
  PublicKey = $pub
  Endpoint = ${publicIp}:$WgPort
  AllowedIPs = $WgPcIp/32
  PersistentKeepalive = 25
and in its [Interface] section:  Address = $WgMacIp/32

Mac public key in the PC's tunnel: $(if ($MacPublicKey) { $MacPublicKey } else { "NONE YET: run the setup again with it" })

Router: forward UDP $WgPort to $lan, and give the PC a fixed address (DHCP reservation).
"@
} else {
    $summary += @"

Give the PC a fixed address on its network (a DHCP reservation in the router), or the
address above may change.
"@
}
$summary += @"

Sleep: a training keeps the PC awake while it runs; Windows sleep settings are not changed.
"@
$sumPath = Join-Path $Data "setup_summary.txt"
[IO.File]::WriteAllText($sumPath, $summary)
Protect $sumPath
Write-Host $summary
Stop-Transcript | Out-Null
Start-Process notepad.exe $sumPath
Read-Host "Done. Press Enter to close"

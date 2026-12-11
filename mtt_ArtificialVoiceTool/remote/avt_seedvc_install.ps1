# Windows x64 only. -Backend is the directory containing avt_seedvc.py.
# Requires Git and uv.exe (PATH or Data\uv). CUDA 12.8 wheels support Blackwell
# (RTX 50 series); use a current NVIDIA driver. Auto reports CPU fallback if
# a CUDA operation fails its startup probe. No separate CUDA toolkit is needed.
# Use original/authorized recordings; external code, models and dependencies
# have separate terms. Commercial-use rights are not guaranteed.
param(
    [Parameter(Mandatory = $true)][string]$Data,
    [Parameter(Mandatory = $true)][string]$Backend
)
$ErrorActionPreference = 'Stop'
if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Seed-VC requires Windows x64' }
$Data = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Data)
$Backend = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Backend)
$adapter = Join-Path $Backend 'avt_seedvc.py'
$venv = Join-Path $Data 'envs\seedvc'
$marker = Join-Path $venv '.avt_ok'
if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker }
if (-not (Test-Path -LiteralPath $adapter -PathType Leaf)) { throw "Missing adapter: $adapter" }
Get-Command git.exe -CommandType Application | Out-Null
$uv = Join-Path $Data 'uv\uv.exe'
if (-not (Test-Path -LiteralPath $uv -PathType Leaf)) { $uv = Join-Path $Data 'uv\bin\uv.exe' }
if (-not (Test-Path -LiteralPath $uv -PathType Leaf)) {
    $uv = (Get-Command uv.exe -CommandType Application | Select-Object -First 1).Source
}

$settings = @{
    UV_PYTHON_INSTALL_DIR = (Join-Path $Data 'seedvc\python')
    UV_PYTHON_BIN_DIR = (Join-Path $Data 'seedvc\bin')
    UV_CACHE_DIR = (Join-Path $Data 'seedvc\cache')
    UV_MANAGED_PYTHON = '1'
    PYTHONNOUSERSITE = '1'
    PYTHONPATH = $null
    PYTHONHOME = $null
}
$saved = @{}
try {
    foreach ($key in $settings.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $settings[$key], 'Process')
    }
    & $uv --no-config venv --allow-existing --python 3.10 $venv
    if ($LASTEXITCODE -ne 0) { throw 'Seed-VC environment creation failed' }
    $py = Join-Path $venv 'Scripts\python.exe'
    & $py $adapter --install $Data $uv
    if ($LASTEXITCODE -ne 0) { throw 'Seed-VC installation or validation failed' }
    Set-Content -LiteralPath $marker -Value 'Seed-VC CLI/import/checkpoint/audio checks passed' -Encoding ASCII
} finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process') }
}

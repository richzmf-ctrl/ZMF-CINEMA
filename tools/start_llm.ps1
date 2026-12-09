# Starts the optional local dialogue model on 127.0.0.1:8080 (loopback only).
# Then start WorldFamilyTreeRTV.exe with --llm.
$Tools = Split-Path -Parent $MyInvocation.MyCommand.Path
$server = Join-Path $Tools "llama\llama-server.exe"
$model = Get-ChildItem -Path (Join-Path $Tools "models") -Filter *.gguf -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not (Test-Path $server)) { Write-Host "llama-server.exe not found. Run install_dependencies.ps1 first."; exit 1 }
if (-not $model) { Write-Host "No .gguf model in tools\models. Run install_dependencies.ps1 or copy one there."; exit 1 }
Write-Host "Starting llama-server with $($model.Name) on 127.0.0.1:8080 (close this window to stop it)"
& $server -m $model.FullName --host 127.0.0.1 --port 8080 -c 2048 -t ([Environment]::ProcessorCount / 2)

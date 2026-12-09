# WorldFamilyTree RTV V0.1.0 - optional dependency installer.
# Downloads ONLY what you approve. Every URL is shown first; nothing runs automatically
# afterwards. Files are placed in this "tools" folder next to the application.
#   FFmpeg      - live streaming to RTV+ and MP4 episode export (recommended)
#   llama.cpp   - optional local language model server for dialogue rephrasing
#   GGUF model  - optional small instruction model for llama.cpp
$ErrorActionPreference = "Stop"
$Tools = Split-Path -Parent $MyInvocation.MyCommand.Path
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Ask($question) {
    $a = Read-Host "$question [y/N]"
    return $a -match '^(y|yes)$'
}
function Fetch($url, $dest) {
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
    $h = (Get-FileHash -Algorithm SHA256 $dest).Hash
    Write-Host "  saved $dest"
    Write-Host "  SHA-256 $h  (compare with the publisher's checksum if one is published)"
}

Write-Host "WorldFamilyTree RTV - optional downloads. Nothing is downloaded without your 'y'." -ForegroundColor Yellow
Write-Host ""

# ---------------------------------------------------------------- FFmpeg
$ffUrl = "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip"
if (Test-Path (Join-Path $Tools "ffmpeg.exe")) {
    Write-Host "FFmpeg already present in tools\." -ForegroundColor Green
} else {
    Write-Host "FFmpeg (GPL build by gyan.dev, ~100 MB) from:`n  $ffUrl"
    if (Ask "Download FFmpeg now?") {
        $zip = Join-Path $env:TEMP "wft_ffmpeg.zip"
        Fetch $ffUrl $zip
        $tmp = Join-Path $env:TEMP "wft_ffmpeg"
        if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
        Expand-Archive -Path $zip -DestinationPath $tmp
        Get-ChildItem -Path $tmp -Recurse -Include ffmpeg.exe, ffprobe.exe | ForEach-Object { Copy-Item $_.FullName $Tools }
        Remove-Item -Recurse -Force $tmp, $zip
        Write-Host "FFmpeg installed to $Tools" -ForegroundColor Green
    }
}

# ---------------------------------------------------------------- llama.cpp
Write-Host ""
$llamaDir = Join-Path $Tools "llama"
if (Test-Path (Join-Path $llamaDir "llama-server.exe")) {
    Write-Host "llama.cpp already present in tools\llama." -ForegroundColor Green
} else {
    Write-Host "Optional: llama.cpp (MIT) CPU build for Windows x64 from the official GitHub releases."
    if (Ask "Look up and download the latest llama.cpp release?") {
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest" -UseBasicParsing
        $asset = $rel.assets | Where-Object { $_.name -match 'bin-win-cpu-x64\.zip$' } | Select-Object -First 1
        if (-not $asset) { Write-Host "No Windows CPU build found in release $($rel.tag_name); skipping." -ForegroundColor Red }
        else {
            Write-Host "Release $($rel.tag_name): $($asset.browser_download_url)"
            if (Ask "Download this file?") {
                $zip = Join-Path $env:TEMP "wft_llama.zip"
                Fetch $asset.browser_download_url $zip
                New-Item -ItemType Directory -Force -Path $llamaDir | Out-Null
                Expand-Archive -Path $zip -DestinationPath $llamaDir -Force
                Remove-Item -Force $zip
                Write-Host "llama.cpp installed to $llamaDir" -ForegroundColor Green
            }
        }
    }
}

# ---------------------------------------------------------------- model
Write-Host ""
$modelDir = Join-Path $Tools "models"
$modelUrl = "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf"
$model = Join-Path $modelDir "qwen2.5-1.5b-instruct-q4_k_m.gguf"
if (Test-Path $model) {
    Write-Host "Model already present." -ForegroundColor Green
} elseif (Test-Path (Join-Path $llamaDir "llama-server.exe")) {
    Write-Host "Optional: Qwen2.5 1.5B Instruct, Q4_K_M (~1.1 GB, Apache-2.0) from:`n  $modelUrl"
    Write-Host "Any other GGUF instruction model can be placed in tools\models instead."
    if (Ask "Download this model?") {
        New-Item -ItemType Directory -Force -Path $modelDir | Out-Null
        Fetch $modelUrl $model
    }
}
Write-Host ""
Write-Host "Done. Start WorldFamilyTreeRTV.exe (add --llm after running tools\start_llm.ps1 to use the local model)."

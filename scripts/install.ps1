# Tess toolchain installer (`tessup`) for Windows
# Usage:
#   irm https://tess-lang.dev/install.ps1 | iex

$ErrorActionPreference = "Stop"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {}

$SelfRepo = if ($env:TESSUP_SELF_REPO) { $env:TESSUP_SELF_REPO } else { "tess-lang/tessup" }
$Repo = if ($env:TESSUP_REPO) { $env:TESSUP_REPO } else { "tess-lang/tess" }
$TessupHome = if ($env:TESSUP_HOME) { $env:TESSUP_HOME } else { Join-Path $HOME ".tess" }
$Toolchain = if ($env:TESSUP_TOOLCHAIN) { $env:TESSUP_TOOLCHAIN } else { "latest" }
$DistServer = if ($env:TESSUP_DIST_SERVER) { $env:TESSUP_DIST_SERVER.TrimEnd("/") } else { "" }
$NoModifyPath = $env:TESSUP_NO_MODIFY_PATH -eq "1"
$NoInstall = $env:TESSUP_NO_INSTALL -eq "1"

$Arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
if ($Arch -ne [System.Runtime.InteropServices.Architecture]::X64) {
    throw "Unsupported Windows architecture: $Arch (currently windows-x86_64 is supported)"
}

$Triple = "windows-x86_64"
$Asset = "tessup-$Triple.exe"
$ApiHeaders = @{ "User-Agent" = "tessup-installer"; "Accept" = "application/vnd.github+json" }
if (-not $DistServer -and $env:GITHUB_TOKEN) {
    $ApiHeaders["Authorization"] = "Bearer $($env:GITHUB_TOKEN)"
}
$DownloadHeaders = @{ "User-Agent" = "tessup-installer" }

$Tag = $env:TESSUP_VERSION
if (-not $Tag) {
    $MetaUrl = if ($DistServer) { "$DistServer/latest.json" } else { "https://api.github.com/repos/$SelfRepo/releases/latest" }
    $Release = Invoke-RestMethod -Uri $MetaUrl -Headers $ApiHeaders
    $Tag = $Release.tag_name
    if (-not $Tag) {
        throw "Failed to resolve latest release tag from $MetaUrl"
    }
}

$BaseUrl = if ($DistServer) { "$DistServer/$Tag" } else { "https://github.com/$SelfRepo/releases/download/$Tag" }

$TmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("tessup-install-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $TmpDir -Force | Out-Null

try {
    $BinTmp = Join-Path $TmpDir $Asset
    $ShaTmp = "$BinTmp.sha256"

    Write-Host "info: downloading $Asset ($Tag)"
    Invoke-WebRequest -Uri "$BaseUrl/$Asset" -OutFile $BinTmp -Headers $DownloadHeaders
    Invoke-WebRequest -Uri "$BaseUrl/$Asset.sha256" -OutFile $ShaTmp -Headers $DownloadHeaders

    Write-Host "info: verifying SHA-256 checksum"
    $Expected = ((Get-Content $ShaTmp -Raw).Trim() -split '\s+')[0].ToLowerInvariant()
    $Actual = (Get-FileHash -Path $BinTmp -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($Expected.Length -ne 64 -or $Expected -ne $Actual) {
        throw "SHA-256 checksum mismatch for $Asset (expected $Expected, got $Actual)"
    }

    $BinDir = Join-Path $TessupHome "bin"
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    $TessupExe = Join-Path $BinDir "tessup.exe"
    Move-Item -Path $BinTmp -Destination $TessupExe -Force

    $env:TESSUP_HOME = $TessupHome
    $env:TESSUP_REPO = $Repo
    $env:TESSUP_SELF_REPO = $SelfRepo
    & $TessupExe setup
    if ($LASTEXITCODE -ne 0) { throw "tessup setup failed (exit $LASTEXITCODE)" }

    if (-not $NoInstall) {
        & $TessupExe install $Toolchain --default
        if ($LASTEXITCODE -ne 0) { throw "tessup install failed (exit $LASTEXITCODE)" }
    }

    if (-not $NoModifyPath) {
        $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
        $Entries = if ($UserPath) { $UserPath -split ";" } else { @() }
        if ($Entries -notcontains $BinDir) {
            $NewPath = if ($UserPath) { "$BinDir;$UserPath" } else { $BinDir }
            [Environment]::SetEnvironmentVariable("Path", $NewPath, "User")
            Write-Host "info: added $BinDir to user PATH"
        }
    }

    Write-Host ""
    Write-Host "Tess toolchain installed to $TessupHome"
    Write-Host "Open a new terminal and verify with:"
    Write-Host "  tess version"
    Write-Host "  tessup show"
} finally {
    Remove-Item -Path $TmpDir -Recurse -Force -ErrorAction SilentlyContinue
}

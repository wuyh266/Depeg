$ErrorActionPreference = 'Stop'

function Get-DockerEngineType {
    param([string]$DockerPath)

    # Docker writes to stderr when its engine is still starting.
    $ErrorActionPreference = 'Continue'
    $engineType = & $DockerPath info --format '{{.OSType}}' 2>$null
    if ($LASTEXITCODE -eq 0) {
        return $engineType
    }
}

$collectorOverride = $null
try {
    Set-Location -LiteralPath (Join-Path $PSScriptRoot '..')
    if (-not (Test-Path -LiteralPath 'compose.yaml' -PathType Leaf)) {
        throw '找不到 compose.yaml。请把启动文件放在 Depeg 项目目录中。'
    }
    if (-not (Test-Path -LiteralPath '.env.docker' -PathType Leaf)) {
        throw '缺少 .env.docker。请先按 deployments/docker.md 完成首次部署。'
    }

    $installRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop')
        (Join-Path $env:ProgramFiles 'Docker\Docker')
    )
    $dockerPath = (Get-Command docker.exe -CommandType Application -TotalCount 1 -ErrorAction SilentlyContinue).Source
    if (-not $dockerPath) {
        $dockerPath = $installRoots | ForEach-Object { Join-Path $_ 'resources\bin\docker.exe' } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    }
    if (-not $dockerPath) {
        throw '找不到 Docker。请确认这台电脑已安装 Docker Desktop。'
    }

    $engineType = Get-DockerEngineType $dockerPath
    if (-not $engineType) {
        if (-not (Get-Process -Name 'Docker Desktop' -ErrorAction SilentlyContinue)) {
            $installRoots = @(Join-Path (Split-Path -Parent $dockerPath) '..\..') + $installRoots
            $desktopPath = $installRoots | ForEach-Object { Join-Path $_ 'Docker Desktop.exe' } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if (-not $desktopPath) {
                throw '找不到 Docker Desktop 程序。请从开始菜单打开 Docker Desktop，再双击重试。'
            }
            Write-Host '正在启动 Docker Desktop...'
            Start-Process -FilePath $desktopPath -WindowStyle Hidden
        }

        Write-Host '正在等待 Docker 引擎就绪...'
        $deadline = (Get-Date).AddMinutes(2)
        do {
            Start-Sleep -Seconds 2
            $engineType = Get-DockerEngineType $dockerPath
        } until ($engineType -or (Get-Date) -ge $deadline)
        if (-not $engineType) {
            throw '等待 Docker 超时。请在 Docker Desktop 中检查启动状态，再双击重试。'
        }
    }
    if ($engineType -ne 'linux') {
        throw '请先在 Docker Desktop 中切换到 Linux 容器，再双击重试。'
    }

    $compose = @('compose', '--env-file', '.env.docker')
    # An older .env.docker may still point to an undeployed sibling checkout.
    if (-not (Test-Path -LiteralPath '..\Depeg-future' -PathType Container)) {
        $sourceSetting = Select-String -LiteralPath '.env.docker' -Pattern '^\s*(?:export\s+)?DEPEG_PYTHON_DIR\s*=' | Select-Object -Last 1
        if ($sourceSetting.Line -match '=\s*["'']?\.\./Depeg-future["'']?\s*(?:#.*)?$') {
            $collectorOverride = [System.IO.Path]::GetTempFileName()
            Set-Content -LiteralPath $collectorOverride -Value 'DEPEG_PYTHON_DIR=' -Encoding Ascii
            $compose += @('--env-file', $collectorOverride)
        }
    }

    Write-Host '正在启动 Depeg 网页和行情采集器...'
    & $dockerPath @compose up -d --build --wait --wait-timeout 180 api collector
    if ($LASTEXITCODE -ne 0) {
        throw 'Depeg 启动失败。请查看上方的 Docker 报错。'
    }

    $binding = & $dockerPath @compose port api 8080
    if ($LASTEXITCODE -ne 0 -or $binding -notmatch ':(?<port>[0-9]+)$') {
        throw '无法读取 Depeg 的网页端口。'
    }
    $url = "http://127.0.0.1:$($Matches['port'])/"
    Invoke-WebRequest -Uri "${url}readyz" -UseBasicParsing -TimeoutSec 5 | Out-Null
    Write-Host "正在打开 $url"
    Start-Process -FilePath $url
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
} finally {
    if ($collectorOverride) {
        Remove-Item -LiteralPath $collectorOverride -ErrorAction SilentlyContinue
    }
}

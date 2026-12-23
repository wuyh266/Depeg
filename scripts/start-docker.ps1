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

function Initialize-DockerEnvironment {
    param([string]$TemplatePath, [string]$EnvPath)

    if (Test-Path -LiteralPath $EnvPath -PathType Leaf) {
        return
    }
    $content = [System.IO.File]::ReadAllText($TemplatePath)
    $random = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        foreach ($name in @('DEPEG_MYSQL_PASSWORD', 'DEPEG_MYSQL_ROOT_PASSWORD', 'DEPEG_JWT_SIGNING_KEY')) {
            $bytes = New-Object byte[] 32
            $random.GetBytes($bytes)
            $value = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
            $content = $content.Replace("$name=", "$name=$value")
        }
    } finally {
        $random.Dispose()
    }
    [System.IO.File]::WriteAllText($EnvPath, $content, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host '首次运行已生成本地 Docker 配置与随机数据库凭据。'
}

try {
    Set-Location -LiteralPath (Join-Path $PSScriptRoot '..')
    if (-not (Test-Path -LiteralPath 'compose.yaml' -PathType Leaf)) {
        throw '找不到 compose.yaml。请把启动文件放在 Depeg 项目目录中。'
    }
    Initialize-DockerEnvironment -TemplatePath (Join-Path (Get-Location).Path 'docker.env.example') -EnvPath (Join-Path (Get-Location).Path '.env.docker')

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
}

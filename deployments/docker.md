# Docker 启动稳定币观察台

准备能运行 Linux 容器的 Docker 和 Docker Compose 2.17 或更新版本。默认从同级 `../Depeg-future` 目录构建行情采集器。若两仓库位于其他位置，在 `.env.docker` 中填写兼容的 `DEPEG_PYTHON_DIR`。

## 首次配置

Windows 首次双击 `Start-Depeg.cmd` 时会自动生成缺失的 `.env.docker` 及独立随机凭据。自动采集无需配置交易所密钥。其他系统或需要手动部署时，可在 `Depeg` 目录运行以下命令。

```powershell
Copy-Item docker.env.example .env.docker
```

打开 `.env.docker`，为 `DEPEG_MYSQL_PASSWORD`、`DEPEG_MYSQL_ROOT_PASSWORD` 和 `DEPEG_JWT_SIGNING_KEY` 分别填写不同的随机十六进制字符串。可以用以下命令生成三行，每行用作一个值。

```powershell
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
try {
    foreach ($i in 1..3) {
        $bytes = New-Object byte[] 32
        $rng.GetBytes($bytes)
        [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
    }
} finally {
    $rng.Dispose()
}
```

默认网页端口是 `8080`。如已被占用，可修改 `DEPEG_PORT`。Python 采集器需要访问 OKX、Kraken 和 Gate 的公开行情接口。若通过宿主机代理访问，可将 `COLLECTOR_PROXY` 设为容器可访问的代理地址，例如 Docker Desktop 上的 `http://host.docker.internal:7890`。

新账号填写用户名、密码和邮箱即可注册。已有账号可直接登录。只有已验证邮箱的密码找回需要配置 SMTP，详见[密码重置邮件配置](../README.md#配置密码重置邮件)。

## 启动与查看

在 Windows 上双击项目根目录的 `Start-Depeg.cmd`。脚本会为首次运行生成本地配置，在需要时启动 Docker Desktop，构建并启动网页和行情采集器，等网页就绪后按实际端口打开默认浏览器。已有配置会继续使用。启动遇到错误时，窗口会保留报错。

也可以在项目根目录运行以下 Compose 命令。请确保相邻的 `Depeg-future` 仓库已更新到支持多币种采集的版本。

```powershell
docker compose --env-file .env.docker up -d --build
docker compose --env-file .env.docker ps -a
```

打开 [稳定币观察台](http://127.0.0.1:8080/)。`migrate` 等 MySQL 就绪后执行数据库迁移，成功时显示 `Exited (0)`。Go 网页和 Python 采集器随后启动。Go 使用 Redis 缓存币种列表，用户账号和登录会话继续保存在 MySQL。

Python 运行 `collect_ohlcv.py`，持续采集 OKX 的 USDC/USDT、USDT/USD、PYUSD/USDT、RLUSD/USDT、USD1/USDT、USDG/USDT、USDS/USDT，Kraken 的 DAI/USD、EURC/EUR，以及 Gate 的 USDY/USDT、USTC/USDT 的已收盘分钟 K 线，并调用镜像内的 Go 导入工具写入同一数据库。用 `COLLECTOR_SYMBOLS` 可指定逗号分隔的现货交易对，如 `kraken:DAI/USD,gateio:USDY/USDT`。每个新资产默认从启动前约 10 分钟开始；`COLLECTOR_BOOTSTRAP_FROM` 可指定 UTC 起点。每个资产根据自身最新开盘时间继续。

市场总览每分钟自动读取已入库行情。用户保存的自动采集分钟行情阈值会在新收盘记录入库后自动检测，并在阈值记录中展示命中结果。

```powershell
docker compose --env-file .env.docker logs --tail 50 migrate api collector
```

这套配置使用自己的 MySQL 数据卷。首次启动会创建新数据库，需要在网页重新注册账号。已有本机数据库的数据需另行迁移。未入库的采集批次保存在单独的数据卷，采集器恢复后会先重试。

```powershell
docker compose --env-file .env.docker down
```

普通 `down` 会保留 MySQL 和待入库批次的数据卷。后续启动沿用同一份 `.env.docker`。MySQL 密码环境变量用于初始化空数据卷，已有数据库的密码通过 MySQL 修改。

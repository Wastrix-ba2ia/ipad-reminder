# 把 iPad提醒App 推到你的 GitHub 仓库，推完 GitHub 会自动开始编译
# 用法：在 PowerShell 里执行下面这行（把仓库地址换成你自己的）
#   powershell -ExecutionPolicy Bypass -File "C:\Users\xiaoxi\Doubao\chats\2026-11-28\new-chat\iPad提醒App\上传到GitHub.ps1" -Repo "https://github.com/你的用户名/ipad-reminder.git"

param(
    [Parameter(Mandatory = $true)]
    [string]$Repo
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

if (-not (Test-Path (Join-Path $root '.github\workflows\build.yml'))) {
    Write-Host "缺少 .github\workflows\build.yml，请确认脚本放在 iPad提醒App 目录里" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path (Join-Path $root '.git'))) {
    git init -b main | Out-Null
    Write-Host "已初始化本地仓库" -ForegroundColor Green
}

git add -A
git -c user.name="xiaoxi" -c user.email="xiaoxi@local" commit -m "当日提醒 iPad App" 2>$null | Out-Null

$existing = git remote 2>$null
if ($existing -contains 'origin') { git remote remove origin }

git remote add origin $Repo

Write-Host "正在推送，会弹出 GitHub 登录窗口，跟着登录一次即可…" -ForegroundColor Yellow
git push -u origin main

Write-Host ""
Write-Host "推送完成。下一步：" -ForegroundColor Green
Write-Host "1. 浏览器打开 $Repo 去掉末尾 .git，点 Actions 标签"
Write-Host "2. 等 build-ipa 变绿勾，进页面底部 Artifacts 下载 Reminder-ipa.zip"
Write-Host "3. 解压得到 Reminder.ipa，用 Sideloadly 签"

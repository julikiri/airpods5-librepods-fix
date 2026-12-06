# ============================================================
#  AirPods x LibrePods 一键修复（Redmi / 小米 HyperOS，MTK 蓝牙栈）
#
#  已验证流程：
#   1. 恢复小米蓝牙扩展 com.xiaomi.bluetooth
#   2. 等扩展把云端资源 fc_support_airpods.json 下载好
#   3. 通过扩展的 ContentProvider 写入耳机型号
#   4. 确保耳机已连接（HFP），扩展会自动把 MAC 写进 L2CAP 白名单
#      （耳机放在充电盒里时 HFP 不会连，白名单也就不会写）
#   5. 卸载扩展，释放它占用的 AACP 通道
#   6. 启动 LibrePods，自检 AACP 是否连上
#
#  说明：白名单是 persist 属性，重启后保留，通常只需成功跑一次。
#        卸载扩展会清掉它的私有资源，所以每次运行可能要等 1~5 分钟重新下载。
# ============================================================

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Root    = $PSScriptRoot
$AdbExe  = Join-Path $Root 'platform-tools\adb.exe'
$ApkPath = Join-Path $Root 'LibrePods-v1.0.4-release.apk'

# ===== 如果你的耳机换了，只改这三行 =====
$MAC_UPPER  = '48:35:AB:43:E6:E4'   # 大写、冒号分隔（用于写型号）
$MAC_LOWER  = '48:35:ab:43:e6:e4'   # 小写（用于匹配白名单日志）
$PRODUCT_ID = '0E20'                # AirPods Pro = 0E20

$PKG_LP  = 'me.kavishdevar.librepods'
$PKG_EXT = 'com.xiaomi.bluetooth'
$ACT_LP  = 'me.kavishdevar.librepods/.MainActivity'

function Line { param([string]$c = '-', [int]$n = 66) Write-Host ($c * $n) }
function Step { param([string]$m) Write-Host ''; Write-Host ('[..] ' + $m) -ForegroundColor Cyan }
function Ok   { param([string]$m) Write-Host ('[OK] ' + $m) -ForegroundColor Green }
function Warn { param([string]$m) Write-Host ('[!]  ' + $m) -ForegroundColor Yellow }
function Err  { param([string]$m) Write-Host ('[X]  ' + $m) -ForegroundColor Red }

function Run-Adb {
    $out = & $AdbExe @args 2>&1 | ForEach-Object { $_.ToString() }
    return (($out | Out-String).Trim())
}

function Test-Pkg {
    param([string]$pkg)
    $o = Run-Adb shell pm list packages --user 0 $pkg
    $lines = $o -split "`r?`n"
    $want = 'package:' + $pkg
    return [bool]($lines | Where-Object { $_.Trim() -eq $want })
}

function Wait-Pkg {
    param([string]$pkg, [int]$seconds)
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Pkg $pkg) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-Device {
    $deadline = (Get-Date).AddSeconds(90)
    $last = ''
    while ((Get-Date) -lt $deadline) {
        $raw = Run-Adb devices
        $lines = $raw -split "`r?`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^List of devices' -and $_ -notmatch '^\*' }
        $devs = @()
        foreach ($l in $lines) {
            $p = $l -split '\s+'
            if ($p.Count -ge 2) { $devs += [pscustomobject]@{ Serial = $p[0]; State = $p[1] } }
        }
        $ready  = @($devs | Where-Object { $_.State -eq 'device' })
        $unauth = @($devs | Where-Object { $_.State -eq 'unauthorized' })
        if ($ready.Count -eq 1) { return $ready[0].Serial }
        if ($ready.Count -gt 1) { Err '检测到多台设备，请只保留一台手机连接。'; return $null }
        if ($unauth.Count -ge 1) {
            if ($last -ne 'unauthorized') { Warn '手机未授权：请在手机上点「允许 USB 调试」。'; $last = 'unauthorized' }
        } elseif ($devs.Count -eq 0) {
            if ($last -ne 'none') { Warn '未检测到设备，请插好 USB 线。'; $last = 'none' }
        }
        Start-Sleep -Seconds 2
    }
    return $null
}

function Log-Tail {
    param([int]$n = 12000)
    return (Run-Adb logcat -d -t $n)
}

function Has-Text {
    param([string]$text, [string]$pattern)
    return [bool]([regex]::IsMatch($text, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase))
}

function Wait-ExtReady {
    param([int]$seconds = 40)
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $pidOut = Run-Adb shell pidof $PKG_EXT
        if ($pidOut -match '^\d+') {
            $svc = Run-Adb shell dumpsys activity services $PKG_EXT
            if (Has-Text $svc 'BluetoothHeadsetService') { return $true }
        }
        Start-Sleep -Seconds 2
    }
    return $false
}

function Invoke-ModelWriteOnce {
    Run-Adb logcat -c | Out-Null
    Run-Adb shell content call --uri content://com.android.bluetooth.ble.app.headsetdata.provider --method onAirPodsProductId --arg $MAC_UPPER --extra ('product_id:s:' + $PRODUCT_ID) | Out-Null
    Start-Sleep -Seconds 2
    $log = Run-Adb logcat -d -t 3000
    return (Has-Text $log ('putString.*data:' + [regex]::Escape($PRODUCT_ID)))
}

function Write-Model {
    param([int]$timeoutSec = 300)
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    $waitNotified = $false
    $lastLog = ''
    while ((Get-Date) -lt $deadline) {
        if (Invoke-ModelWriteOnce) { return $true }
        $log = Run-Adb logcat -d -t 3000
        $lastLog = $log
        if (-not $waitNotified -and (Has-Text $log 'file is not exist')) {
            Warn '扩展的云端资源还没下载好，正在等待自动同步（可能需要 1~5 分钟）...'
            $waitNotified = $true
        }
        Start-Sleep -Seconds 4
    }
    Write-Host ('     最后一次日志：' + $lastLog) -ForegroundColor DarkGray
    return $false
}

# HFP 是否真的连上了（耳机在充电盒里时不会连，白名单也就不会写）
function Test-HfpConnected {
    $d = Run-Adb shell dumpsys bluetooth_manager
    $lines = $d -split "`r?`n"
    $inHfp = $false
    foreach ($ln in $lines) {
        if ($ln -match '^Profile: HeadsetService') { $inHfp = $true; continue }
        if ($inHfp -and $ln -match '^Profile: ') { break }
        if ($inHfp -and $ln -match 'mCurrentState:\s*Connected') { return $true }
    }
    return $false
}

function Restart-Bluetooth {
    Run-Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
    Run-Adb shell wm dismiss-keyguard | Out-Null
    Run-Adb shell cmd bluetooth_manager disable | Out-Null
    Start-Sleep -Seconds 5
    Run-Adb shell cmd bluetooth_manager enable | Out-Null
}

function Wait-WhitelistLog {
    param([int]$seconds)
    $macEsc = [regex]::Escape($MAC_LOWER)
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        $log = Log-Tail 30000
        if (Has-Text $log ('addToWhitelist:\s*' + $macEsc + ';')) { return $true }
        if (Has-Text $log 'device has added') { return $true }
    }
    return $false
}

function Trigger-Whitelist {
    param([int]$waitHfpSec = 180, [int]$waitWriteSec = 75)
    $macEsc = [regex]::Escape($MAC_LOWER)

    # 0) 历史日志里可能已经写过
    if (Has-Text (Log-Tail 30000) ('addToWhitelist:\s*' + $macEsc + ';')) {
        Ok '白名单日志已存在'
        return $true
    }

    # 1) 关键：白名单只在 HFP 真正连上时才写。耳机在盒子里 -> HFP 不连 -> 永远不写。
    if (-not (Test-HfpConnected)) {
        Warn '现在没有检测到耳机的 HFP（通话）连接。'
        Warn '请把 AirPods 从充电盒拿出来戴上，让手机连上它。本工具会等待...'
        $deadline = (Get-Date).AddSeconds($waitHfpSec)
        $toggleDone = $false
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 3
            if (Test-HfpConnected) { break }
            if (-not $toggleDone -and ((Get-Date) -gt $deadline.AddSeconds(-$waitHfpSec + 40))) {
                Warn '等待 40 秒仍未连上，尝试重启一次蓝牙...'
                Restart-Bluetooth
                $toggleDone = $true
            }
        }
    }

    if (-not (Test-HfpConnected)) {
        Warn '仍未检测到耳机 HFP 连接，无法写白名单。'
        return $false
    }
    Ok '耳机 HFP 已连接'

    # 2) HFP 连上后，扩展会自动把 MAC 写进白名单（刚连上通常 2 秒内就写）
    if (Wait-WhitelistLog 20) { return $true }

    # 3) 已连但没写（连接事件早于接收器注册，或日志已被冲掉）：强制重连一次
    Warn '白名单还没写入，重启一次蓝牙强制重连...'
    Restart-Bluetooth
    if (Wait-WhitelistLog $waitWriteSec) { return $true }
    return $false
}

Line '='
Write-Host '  AirPods x LibrePods 一键修复工具' -ForegroundColor White
Write-Host '  适用：Redmi / 小米 HyperOS（MTK 蓝牙栈）' -ForegroundColor DarkGray
Line '='

if (-not (Test-Path $AdbExe)) { Err ('找不到 adb：' + $AdbExe); exit 2 }

Step '启动 adb 服务'
Run-Adb start-server | Out-Null
$serial = Wait-Device
if (-not $serial) {
    Err '没有可用的已授权设备。请确认：USB 线已连接、已开启 USB 调试、并在手机上允许本电脑。'
    exit 3
}
Ok ('设备已连接：' + $serial)
$model = Run-Adb shell getprop ro.product.model
$os    = Run-Adb shell getprop ro.mi.os.version.incremental
Write-Host ('     型号：' + $model + '   系统：' + $os)

Step '检查蓝牙状态'
$bt = Run-Adb shell settings get global bluetooth_on
if ($bt -ne '1') {
    Warn '蓝牙未开启，正在开启...'
    Run-Adb shell cmd bluetooth_manager enable | Out-Null
    Start-Sleep -Seconds 4
    $bt = Run-Adb shell settings get global bluetooth_on
}
if ($bt -eq '1') { Ok '蓝牙已开启' } else { Warn '蓝牙可能未开启，请手动打开后重试。' }

Step ('检查小米蓝牙扩展（' + $PKG_EXT + '）')
if (Test-Pkg $PKG_EXT) {
    Ok '扩展已安装'
} else {
    Warn '扩展未安装，正在恢复系统自带版本...'
    $r = Run-Adb shell pm install-existing --user 0 $PKG_EXT
    Start-Sleep -Seconds 2
    if (-not (Wait-Pkg $PKG_EXT 25)) {
        Err '恢复扩展失败。请确认这是小米/Redmi 系统，且扩展未被彻底删除。'
        Err ('adb 输出：' + $r)
        exit 4
    }
    Ok '扩展已恢复'
}

Step '等待扩展服务就绪'
if (Wait-ExtReady 45) { Ok '扩展服务已就绪' }
else { Warn '暂未看到扩展服务，继续尝试（系统可能会稍后自动拉起）。' }

Step ('写入耳机型号（' + $PRODUCT_ID + '）')
if (Invoke-ModelWriteOnce) {
    Ok '型号已写入扩展存储'
} else {
    # 刚装回的扩展还没有云端资源，需要开关一次蓝牙来启动 MiuiFastConnectService 触发下载
    Warn '扩展资源尚未就绪，先重启一次蓝牙触发云端同步...'
    Run-Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
    Run-Adb shell wm dismiss-keyguard | Out-Null
    Run-Adb shell cmd bluetooth_manager disable | Out-Null
    Start-Sleep -Seconds 5
    Run-Adb shell cmd bluetooth_manager enable | Out-Null
    Start-Sleep -Seconds 10
    if (Write-Model 300) {
        Ok '型号已写入扩展存储'
    } else {
        Err '型号写入失败，无法继续。'
        Err '请确认：手机已联网、耳机已配对、小米蓝牙扩展已恢复，然后重新运行本工具。'
        exit 4
    }
}

Step '确保耳机已连接，等待蓝牙栈写入白名单'
if (-not (Test-HfpConnected)) {
    Warn '当前未检测到耳机 HFP 连接，请把 AirPods 从充电盒拿出来戴上。'
}

$whitelistOk = Trigger-Whitelist
if ($whitelistOk) { Ok '白名单已生效' }
else { Warn '未捕获到白名单日志，继续尝试连接 LibrePods。' }

Step '卸载小米蓝牙扩展（释放 AACP 通道）'
$r = Run-Adb shell pm uninstall --user 0 $PKG_EXT
Start-Sleep -Seconds 3
if (Test-Pkg $PKG_EXT) { Warn ('扩展似乎仍在，输出：' + $r) }
else { Ok '扩展已卸载（下次运行本工具会自动恢复）' }

Step '检查 LibrePods'
if (-not (Test-Pkg $PKG_LP)) {
    if (Test-Path $ApkPath) {
        Warn '未安装 LibrePods，正在安装内置 APK...'
        $r = Run-Adb install -r $ApkPath
        if (-not (Has-Text $r 'Success') -and (Has-Text $r 'INSTALL_FAILED_UPDATE_INCOMPATIBLE')) {
            Warn '手机里有同包名但签名不同的版本，先卸载再装...'
            Run-Adb uninstall $PKG_LP | Out-Null
            Start-Sleep -Seconds 2
            $r = Run-Adb install $ApkPath
        }
        if (-not (Has-Text $r 'Success')) {
            Err ('安装失败：' + $r)
            if (Has-Text $r 'INSTALL_FAILED_USER_RESTRICTED') {
                Err '小米 / HyperOS 需要先开启「USB 安装」：'
                Err '  设置 → 开发者选项 → 打开「USB 安装」（可能要登录小米账号）'
            }
            if (Has-Text $r 'INSTALL_FAILED_INSUFFICIENT_STORAGE') {
                Err '手机存储空间不足，清理后重试。'
            }
            exit 5
        }
        Ok 'LibrePods 已安装'
    } else {
        Err ('未安装 LibrePods，且找不到内置 APK：' + $ApkPath)
        exit 5
    }
} else { Ok 'LibrePods 已安装' }

Step '授予必要权限'
foreach ($p in @('android.permission.BLUETOOTH_SCAN','android.permission.BLUETOOTH_CONNECT','android.permission.POST_NOTIFICATIONS','android.permission.ACCESS_FINE_LOCATION','android.permission.READ_PHONE_STATE')) {
    Run-Adb shell pm grant $PKG_LP $p | Out-Null
}
Ok '权限已处理（已授权的会跳过）'

Step '启动 LibrePods 并等待 AACP 连接'
Run-Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
Run-Adb shell wm dismiss-keyguard | Out-Null
Run-Adb shell am force-stop $PKG_LP | Out-Null
Start-Sleep -Seconds 2
Run-Adb logcat -c | Out-Null
$r = Run-Adb shell am start -n $ACT_LP
if (Has-Text $r 'Error|does not exist|Unable') {
    Run-Adb shell monkey -p $PKG_LP -c android.intent.category.LAUNCHER 1 | Out-Null
}

$connected = $false
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 3
    $log = Log-Tail 20000
    if (Has-Text $log 'AACPManager') { $connected = $true; break }
    if (Has-Text $log 'AirPods connected|Control command received') { $connected = $true; break }
}
if (-not $connected) {
    Warn '首次未连上，重新触发一次耳机连接...'
    Run-Adb shell cmd bluetooth_manager disable | Out-Null
    Start-Sleep -Seconds 5
    Run-Adb shell cmd bluetooth_manager enable | Out-Null
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 3
        $log = Log-Tail 20000
        if (Has-Text $log 'AACPManager') { $connected = $true; break }
        if (Has-Text $log 'AirPods connected|Control command received') { $connected = $true; break }
    }
}

Step '加入电池优化白名单'
Run-Adb shell dumpsys deviceidle whitelist +$PKG_LP | Out-Null
Ok '已加入（减少后台被杀）'

Line '='
if ($connected) {
    Ok '全部完成：LibrePods 已连上 AirPods。'
    Write-Host '     打开 LibrePods 即可切换 通透 / 降噪 / 自适应。' -ForegroundColor Green
    exit 0
} elseif ($whitelistOk) {
    Warn '白名单已写入，但 LibrePods 暂未连上。'
    Write-Host '     请打开 LibrePods 手动点一下连接，或再运行一次本工具。' -ForegroundColor Yellow
    exit 6
} else {
    Err '未能完成。请检查：'
    Write-Host '     1) 把 AirPods 从充电盒拿出来戴上，确认手机已连上它；' -ForegroundColor Yellow
    Write-Host '     2) 手机蓝牙已开启、已联网；' -ForegroundColor Yellow
    Write-Host '     3) 再双击运行一次本工具。' -ForegroundColor Yellow
    exit 7
}

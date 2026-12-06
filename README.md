# AirPods 5 × LibrePods 一键修复（Redmi / 小米 HyperOS）

让**国行 AirPods** 在 Redmi / 小米 HyperOS 上，用 [LibrePods](https://github.com/librepods-org/librepods) 正常切换
**通透 / 降噪 / 自适应**，并显示左耳、右耳、充电盒电量。

不需要 root，不需要 Xposed。Windows 上双击一次，全程自动。

![模式切换](images/lp_anc.png)

---

## 先说清楚：这是 AI 做的

这个仓库里的脚本、文档、调试过程，基本都是 **AI 代理**（OpenCode 里的 AI，通过 adb 在真机上一边试一边写）搞出来的。
人类只做了几件事：把手机和耳机接上、点「允许 USB 调试」、在需要的时候把耳机从盒子里拿出来、以及决定要不要继续往下试。

所以：

- **别觉得作者很厉害** —— 代码不是手写的，是 AI 反复试错调出来的；
- **但也别担心是瞎编的** —— 每一步都在真机上验证过：写型号、白名单落盘、AACP 连接，都有实际日志为证；
- **AI 会犯错** —— 这份代码同样可能有 bug，用之前建议自己扫一眼，风险自负。

如果你也是拿 AI 跑出来的，欢迎直接提 PR 改进。

---

## 这个工具解决什么问题

国行 AirPods 在小米（MTK 蓝牙栈）上可以正常听歌，但 LibrePods 这类走 AACP 私有协议的应用连不上，
日志里会看到：

```
l2c_fcr_chk_chan_modes: L2CAP - Peer does not support our desired channel types
```

原因是 MTK 蓝牙栈默认请求 enhanced retransmission 模式，而 AirPods 只支持 L2CAP Basic Mode。
MTK 留了一个白名单，只有 MAC 在白名单里才强制 Basic Mode：

```
persist.bluetooth.l2cap.connect.fcr.basic.mode.whitelist
```

这个工具做的事，就是借助小米自带的蓝牙扩展（`com.xiaomi.bluetooth`）把这副耳机的 MAC 写进白名单，
然后卸载扩展释放 AACP 通道，交给 LibrePods 连接。

完整原理、每一步 adb 命令和踩坑记录见
[国行AirPods在Redmi上使用LibrePods完整教程.txt](国行AirPods在Redmi上使用LibrePods完整教程.txt)。

---

## 适用范围（重要）

**只针对这一副耳机 + 这一套系统实测通过：**

| 项目 | 值 |
|---|---|
| 耳机 | 国行 AirPods 5 |
| 耳机 MAC | `48:35:AB:43:E6:E4` |
| product_id | `0E20` |
| 手机 | Redmi 2407FRK8EC（rothko） |
| 系统 | HyperOS OS3.0.308.0.WNNCNXM / Android 16 |

换耳机或换机型时，需要改 `fix.ps1` 顶部三行：

```powershell
$MAC_UPPER  = '48:35:AB:43:E6:E4'
$MAC_LOWER  = '48:35:ab:43:e6:e4'
$PRODUCT_ID = '0E20'
```

否则写型号和白名单都会失败。**本工具不保证在其他耳机/机型上可用。**

---

## 下载

到 [Releases](../../releases/latest) 下载 `AirPods5-LibrePods-OneClickFix.zip`（约 13 MB，已内置 adb 和 LibrePods APK）。

解压后结构：

```
AirPods5-LibrePods一键修复\
  ├ 一键修复.bat                  ← 双击这个
  ├ fix.ps1                       ← 实际逻辑
  ├ 使用说明.txt
  ├ LibrePods-v1.0.4-release.apk
  └ platform-tools\adb.exe
```

---

## 使用方法

### 全新机 / 第一次使用

1. 手机开机、连上 Wi-Fi
2. 设置 → 关于手机 → 连点「版本号」打开开发者选项
   → 打开 **「USB 调试」「USB 调试（安全设置）」「USB 安装」**
3. 打开蓝牙，把 AirPods 从充电盒**拿出来戴上**，完成配对，确认显示「已连接」
4. 用数据线连电脑，手机上弹「允许 USB 调试吗？」点**允许**
5. 双击 `一键修复.bat`，等它跑完
6. 窗口提示「请把 AirPods 从充电盒拿出来戴上」时，确保耳机已戴着，脚本会自己继续

看到 `[OK] 全部完成：LibrePods 已连上 AirPods。` 就成功了。

> **「USB 安装」一定要开。** 小米默认禁止通过 USB 装应用，没开的话会报
> `INSTALL_FAILED_USER_RESTRICTED`，工具装不上 LibrePods。

### 工具会自动完成

1. 检查/恢复小米蓝牙扩展
2. 等扩展下载云端资源 `fc_support_airpods.json`
3. 通过扩展的 ContentProvider 写入耳机型号
4. 等耳机 HFP 连上，扩展自动把 MAC 写进白名单
5. 卸载扩展，释放 AACP 通道
6. 安装（如果没装）、授权并启动 LibrePods，自检是否连上

整个过程约 2~6 分钟。首次可能要等扩展下载资源，属正常现象。

---

## 常见问题

**Q：为什么一定要把耳机从盒子里拿出来？**
耳机在充电盒里时 HFP（通话）不会连接，而白名单只在 HFP 真正连上的瞬间才写入。
只打开盒盖不算。

**Q：报 `INSTALL_FAILED_USER_RESTRICTED`？**
去开发者选项打开「USB 安装」（有的机型要登录小米账号才能开）。

**Q：报 `fcr_basic is_dev_in_white_list = false`？**
白名单没写进去。确认耳机已连上（手机蓝牙里显示「已连接」），再跑一次工具。

**Q：`adb shell getprop` 读白名单是空的？**
SELinux 限制，正常。以蓝牙栈日志里的 `fcr_basic is_dev_in_white_list = true` 为准。

**Q：以后要恢复小米蓝牙扩展？**
```bat
platform-tools\adb.exe shell pm install-existing --user 0 com.xiaomi.bluetooth
```
注意：扩展重新启用后会重新占用 AACP 通道，LibrePods 就连不上了。需要恢复时直接再跑一次本工具。

**Q：LibrePods 用哪个版本？**
v1.0.4 FOSS 版。v2.0.0-alpha.4 在 HyperOS 上打开就 ANR（socket.connect 阻塞主线程），不要用。

---

## 风险提示

- 本工具会**临时卸载系统组件** `com.xiaomi.bluetooth`，并写入 `persist` 属性。
- 卸载扩展后，小米自家耳机的弹窗/快连功能会消失；普通蓝牙听歌不受影响。
- 白名单是 persist 属性，重启后保留；卸载扩展会清掉扩展自己的私有资源，下次运行需重新下载。
- 请自行评估风险，重要数据先备份。

---

## 鸣谢

- [LibrePods](https://github.com/librepods-org/librepods) —— AirPods 私有协议的开源实现
- [Capod #538](https://github.com/d4rken-org/capod/issues/538) —— 相关的 MTK L2CAP 讨论
- Android platform-tools（adb），随包分发

## License

脚本部分可自由使用、修改、再分发。
LibrePods APK 版权归其作者所有，遵循其原始许可证。

# TB323FU Omarchy 4.6.2 适配技术说明

本文档说明 `omarchy-y700-gen5` 针对联想拯救者 Y700 第五代（`TB323FU` / `baldur`）的关键适配设计与原因。

## 1. 显示面板、缩放与方向映射

- 依据 `tb323fu-linux` 的 `kernel/dts/baldur-display.dtsi` 与 `docs/hardware-status.md`，TB323FU 内屏 `DSI-1` 为 CSOT / Novatek NT36523 双 DSI 面板，**物理分辨率为 `1904×3040`（竖屏原生）**，Linux 下提供 `90 / 120 / 144 / 164 Hz` 刷新率（`165 Hz` 以 `164 Hz` 暴露以避免水平消隐欠载）。
- 默认缩放设为 `scale = 2`（整数缩放），横屏逻辑分辨率为 `1520×952`，在 8.8 英寸屏幕上字号与触控点击区域适中；外接 USB-C DisplayPort / HDMI 显示器保持 Omarchy 默认自动缩放。
- 由于物理方向是竖屏原生，横屏对应 Hyprland `transform` 的 `1`（90°）或 `3`（270°）。实机已验证四向映射：`ORIENT_NORMAL=0`、`ORIENT_LEFT_UP=1`、`ORIENT_BOTTOM_UP=2`、`ORIENT_RIGHT_UP=3`，全部集中放在 `/etc/tb323fu/tablet-display.conf` 中，无需重编即可调整。
- 适配 Hyprland 0.57.2 Lua IPC，`tb323fu-hypr-autorotate` 与 `tb323fu-refresh-cycle` 统一通过 `hyprctl eval` 更新 `hl.monitor` / `hl.config`（`touchdevice` / `tablet`）；同时监听 `iio-sensor-proxy` 服务重现，重启后自动重新订阅加速度计。
- 吸收 `Y700-Next/linux/display/rotsync` 的实机经验：`iio-sensor-proxy` 在熄屏唤醒瞬间可能先上报 `undefined` 方向。`tb323fu-hypr-autorotate` 会直接忽略 `undefined`，并对有效方向变更做 `350 ms` 防抖，避免亮屏瞬间画面乱转。
- 触控（`NVTCapacitiveTouchScreen` / NT36536）与手写笔坐标在 `hypr-tablet.lua` 与每次旋转批处理中均显式绑定到 `DSI-1` 并同步 `transform`。

## 2. 扬声器安全保护链（关键）

- TB323FU 使用双扬声器 `AW882xx` 功放，与 `erhai` 的 6 扬声器拓扑完全不同。
- `tb323fu-linux` 的 `tb323fu-audio.service` 默认把功放衰减设为安全值（`159`，约低 16 dB）。只有在用户级 `pipewire.service` 与保护滤波链 `effect_input.speakers` 正常建立后，`tb323fu-speaker-gain.service` 才会把功放切换到受保护响度（`21`）。
- 因此构建脚本**强制启用** `--global enable tb323fu-speaker-gain`，并包含 `swh-plugins`、`pipewire`、`wireplumber`、`alsa-ucm-conf`、`alsa-utils`。不要绕过滤波链或直接调大 `aw_dev_*_volume`。

## 3. 传感器（`hexagonrpcd` / SSC）补齐方案

- Arch Linux ARM 官方仓库未提供 `hexagonrpcd` 与 `libhexagonrpc`。
- `tools/build-omarchy-rootfs.sh` 提供两个可选参数：
  - `--hexagonrpcd-from <DIR>`：从已安装 `hexagonrpcd` 的 arm64 根文件系统（如 Debian）拷贝二进制、共享库、systemd 单元与 udev 规则（与 `tb323fu-linux/rootfs/arch/build-rootfs.sh` 一致）。
  - `--hexagonrpcd-deb <PATH...>`：从 Debian arm64 `.deb` 包直接解包到目标 rootfs，自动创建 `fastrpc` 系统用户并启用 `hexagonrpcd`。
- 缺少 `hexagonrpcd` 时系统仍可正常启动，但加速度计/自动旋转/自动亮度不可用。

## 4. 必须屏蔽的冲突服务

| 服务 | 屏蔽原因 |
| :--- | :--- |
| `rmtfs.service`、`tqftpserv.service` | `tb323fu-linux` 明确警告 `rmtfs -s` 会拉起基带，基带崩溃会导致整颗 SoC 复位重启 |
| `bootmac-bluetooth.service` | 使用 `tb323fu-btaddr.service` 读取设备专属 `/etc/tb323fu/bt-address` |
| `omarchy-power-profiles-daemon`（排除安装） | 电源档位统一由 `tb323fu-helperd` 接管（控制 GPU/CPU 限频、板温策略、Wi-Fi 节能），避免双写冲突 |
| `omarchy-shutdown-ramfs.{timer,service}` | ABL 直接从 `boot_a` 引导 ext4 根分区，不适用 UEFI/Limine/snapper 关机 ramfs |
| `omarchy-provision-owner.service` | rootfs 构建阶段已完成用户预置与 `greetd` 自动登录 |

## 5. Hyprland Lua 与 Quickshell 平板交互

- Omarchy 4.6.2 使用 Hyprland 0.57.2 Lua 配置，`tb323fu-omarchy-support` 通过在 `/etc/skel/.config/hypr/hyprland.lua` 与用户 `~/.config/hypr/hyprland.lua` 末尾追加 `dofile("/usr/share/tb323fu-omarchy/hypr-tablet.lua")` 无侵入挂载。
- 平板控制中心以原生 Quickshell Bar Widget + `PopupCard` 实现（`tb323fu.tablet-controls`），未展开时不启动任何后台轮询定时器；全部底层控制通过 `tb323fu-ctl --json status` 和本包脚本完成，不直接写入受保护 sysfs 节点。包含相机背灯 `aw22127` 五档模式、旁路充电、双击亮屏、手电筒、刷新率、旋转锁、性能模式、`tb323fu-settings` 入口与二次确认切回 Android。
- 触摸屏屏幕键盘采用自研原生 Wayland Overlay 键盘 `tb323fu-fcitx5-osk`（GTK4 + `gtk4-layer-shell`，`Layer.OVERLAY` + `KeyboardMode.NONE` + `set_focusable(False)`），重新显示时 unmap/re-present 以叠加在 Omarchy 全屏 `omarchy-keyboard-panel` 上方，不会在点击 Wi-Fi 密码框时误关弹窗。
  - **Omarchy 实时主题引擎**：监听 `~/.local/state/omarchy/current/theme.generation`、`~/.config/omarchy/shell.toml` 与 `~/.config/fontconfig/fonts.conf`，实时解析 `colors.toml`、`shell.toml`（含 `popups.border` / `popups.background-alpha`）、`fc-match monospace` 与 Hyprland `decoration:rounding`，兼容深色/浅色主题切换且无需重启。
  - **Android Gboard 布局**：采用 20 列等宽 `Gtk.Grid` 实现标准半键交错（`a..l`）与加宽空格键（40% 宽），精简 4 行主键盘支持长按右上角提示输入数字/符号（可选顶栏 `123` 开关切换独立数字行）；双模顶栏在无输入时展示工具条（剪贴板、编辑/Fn、数字行、缩放、浮/底切换、收起），有 preedit/候选词时自动切换为 Fcitx5 候选栏；包含 `?123` / `=\<` 双符号页、文本编辑/Linux 控制页（`Esc`/`Tab`/`Ctrl`/`Alt`/方向键/全选/通用复制/剪切/粘贴/撤销/重做）及 `F1–F12` 页，并随中/英文输入法自动切换 `，`/`。`/`中`/`拼音` 与 `,`/`.`/`EN`/`English`。
  - **内置剪贴板面板**：直接读取 `~/.local/state/omarchy/clipboard-history.json` 并监听变动，通过 `~/.config/tb323fu/clipboard-pins.json`（`0600` 原子写入）持久化置顶项与隐藏项（支持自动解除重复制项隐藏）；点击卡片通过 `wl-copy` + `hyprctl dispatch 'o.universal_paste'` 通用粘贴（终端 `Ctrl+Shift+V`、其余 `Ctrl+V`），支持二次确认清空未固定历史（调用 `omarchy.clipboard confirmClearHistory`）。
  - 支持 **`浮` / `底`** 切换底部全宽与悬浮小键盘，悬浮模式支持 `⠿` 手柄拖拽移动、`−`/`+` 缩放（`340–860px`）、紧凑/迷你密度自适应与 `~/.config/tb323fu/osk.json` 持久化（含横竖屏独立坐标），并暴露 `org.tb323fu.Osk1` D-Bus 控制接口（含 `SetPage`）。
  - 虚拟触控板 `usr/share/tb323fu-omarchy/trackpad/shell.qml` 同步接入 Omarchy 实时主题引擎（`colors.toml`、`shell.toml`、`decoration:rounding` 与 `monospace`），保留 `tb323fu-trackpad-injector` 死区命中框及 IPC 协议，采用凹陷点阵触控区与状态胶囊指示。
  - 配合 `~/.config/fcitx5/conf/waylandim.conf` 的 `PreferKeyEvent=False`（使 `fcitx5` `waylandim` 经 `zwp_input_method_v2.commit_string()` 正确提交大写与符号），`Ctrl`/`Alt` 组合键通过 `wtype` 发送真实 Wayland 修饰键。
  - 兼容 Fcitx5 拼音与 `fcitx5-rime`（含万象拼音 `rime-wanxiang` + `wanxiang-lts-zh-hans.gram`），候选词单次渲染上限 40 条以避免 ~200 条扁平列表造成卡顿。
  - 由 `tb323fu-osk-watcher` 检测外接物理键盘插拔自动管理；手动开关优先级高于自动逻辑。
- **空闲与电源键管理**：`/etc/tb323fu/hypridle.conf` 经 `tb323fu-idle-action` 将 `120s` 调暗 → `180s` 自动锁屏并关屏 → `300s` `s2idle` 挂起全部路由至 `tb323fu-screen-power`（`dim` / `undim` 保留调暗前的原始亮度，尊重 Omarchy `stay-awake` 开关及应用防休眠抑制器，且 `180s` 关屏后不绑定 `on-resume`，仅双击或电源键唤醒至锁屏）；`XF86PowerOff` 经 `tb323fu-screen-power toggle` 绑定短按熄屏/唤醒，并由 `tb323fu-resume-stamp`（`systemd-sleep` `post` 钩子）、`tb323fu-screen-power after-resume` 与单调时钟构成三重唤醒防抖。
- USB 网卡直连：`etc/systemd/network/70-tb323fu-usb0.network` 在 `usb0` 上运行 `192.168.7.2/24` DHCP（`EmitDNS=no`、`EmitRouter=no`），配合 `etc/NetworkManager/conf.d/tb323fu-usb0.conf` 避免 NetworkManager 抢管。
- 可选边缘/三指手势通过 `tb323fu-touch-gestures` 封装 `lisgd`（未安装时优雅退出）。
- Chrome 包装器 `/usr/bin/tb323fu-google-chrome` 保持单命令 `Exec=` 形式，兼容 `omarchy-launch-browser` / `omarchy-launch-webapp` 解析；默认注入 Wayland 原生、触控、Wayland IME 与 `--touch-selection-strategy=direction`，并合并 `chrome-flags.conf` 的 `--enable-features=`（避免覆盖 `OverlayScrollbar` 等选项），额外启用 `TouchTextEditingRedesign` 与 `LongPressLinkSelectText` 优化触屏选词复制；Adreno 840 若出现局部花屏可在 `/etc/tb323fu/chrome.conf` 开启 `ENABLE_FD_FLUSH=1`。

## 6. pacman 更新保护

- `/etc/pacman.conf` 中 `[omarchy]` 置顶，并排除 `linux-aarch64`、`mkinitcpio`、`mkinitcpio-busybox`。
- 通过 `IgnorePkg = tb323fu-platform tb323fu-helper tb323fu-settings tb323fu-omarchy-support linux-aarch64 mkinitcpio` 防止系统滚动更新误装发行版内核或覆盖平板专用包。
- 内核与驱动模块默认由 `boot_a` 镜像的 initramfs 共享挂载（`/lib/modules/$(uname -r)`），升级内核统一走 `tb323fu-ctl kernel`。

## 7. Omamobile 触屏组件拆件适配

在不替换 Fcitx5 + 万象拼音 OSK、不强制单窗口最大化的前提下，从 [omamobile/omamobile](https://github.com/omamobile/omamobile)（MIT）拆分并适配了以下能力：

- **`tb323fu.quicksettings`**：下拉快捷控制中心与通知栏（Wi-Fi/蓝牙子面板、亮度/音量滑块、MPRIS 媒体卡片、通知历史与滑动消除），并替换/新增平板专属磁贴（旋转锁、虚拟触控板、屏幕键盘、手电筒、旁路充电、刷新率、休眠、锁屏）。
- **`tb323fu.switcher`**：卡片式多任务切换器（支持上滑关闭、长按分屏/移至独立工作区，底层由 `/usr/bin/tb323fu-window-action` 通过 Hyprland Lua IPC 执行）。
- **`tb323fu-back-action`**：左右边缘内滑智能返回（优先收起 OSK → 隐藏已打开的快捷面板/切换器 → 发送 `Escape`）。
- **`tb323fu-apply-omarchy-touch` + pacman Hook `95-tb323fu-omarchy-touch.hook`**：幂等修补 Omarchy 4.6.2 的 `/etc/pam.d/omarchy-lock-password`、锁屏内嵌双模触屏键盘 `TouchKeypad.qml`（`ABC` 全键盘 + `123`/符号键盘）、Polkit 虚拟键盘兼容、通知横幅滑动关闭与常驻 `✕`、`notifications forget` IPC 及菜单右滑返回。
- **Chromium 长按右键（默认关闭，按需开启）**：并入 `tb323fu-two-finger-rightclick`，默认 `CHROMIUM_LONGPRESS=0` 以免抢占浏览器原生长按选词/复制手柄；双指轻点右键默认在浏览器内也生效（可通过 `TWO_FINGER_SKIP_CLASSES` 排除）。如需在浏览器内恢复单指原地长按 500 ms 右键，可设置环境变量 `CHROMIUM_LONGPRESS=1`。
- **纯 `wl_touch` 弹窗/选词路由插件（`tools/touch-popup/tb323fu-touch-popup.cpp` + `tools/build-touch-popup.sh`，`0.3.0`）**：在 `hyprgrass.so` 之后加载（并保留幂等 `arm_post()` 调用），解决两项根因冲突：
  1. `hyprgrass.so` 在函数局部静态变量中注册触控钩子且 `pluginExit()` 为空，导致其 `onTouchDown` 始终先于后续插件执行并无条件调用 `refocus()` 发送合成 `wl_pointer` 移动；插件改用与加载顺序无关的 `input.mouse.move` 拦截，仅当 `m_lastInputTouch && !m_lastInputTablet` 且无拖拽/DnD、命中已聚焦 Wayland 窗口及其弹出层/子表面（含 Chrome `WaylandBubble`「复制」浮条与允许轻微溢出边界）时取消合成鼠标移动（含 `+0.5` 亚像素回退），不影响真实鼠标、虚拟触控板及顶层/覆盖层图层。
  2. `hyprgrass` 的 `GestureManager::onTouchUp()` 依赖 `g_pInputManager->m_touchData.touchFocusSurface`，此前直接取消 `CInputManager::onTouchDown()` 导致该字段为空、每次抬指都被 `hyprgrass` 强制置为 `SEND_CANCEL`（向客户端发送 `wl_touch::cancel` 而非 `wl_touch::up`）；现于投递 `sendTouchDown()` 时同步以持久的窗口根表面填充 `m_touchData`，确保正常轻点/拖选均发出 `wl_touch::up`、仅多指手势中途接管时发出 `sendTouchCancel()`。

## 8. 平滑熄屏/亮屏、自动锁屏、双击唤醒与旋转动画

- **统一屏幕电源与 gamma 渐变（`/usr/bin/tb323fu-screen-power`）**：通过 `flock` 串行化 `sleep` / `sleep-now` / `blank` / `wake` / `lock-wake` / `after-resume` / `before-sleep` / `toggle` / `ensure-lit`，直接读取 `/sys/class/drm/card1-DSI-1/dpms`（`~0.1 ms`），并配合 `/usr/lib/udev/rules.d/71-tb323fu-backlight.rules` 授予 `video` 组直接读写 `aw99706-backlight` 的权限。
  - 熄屏先异步发起 `omarchy-shell lock lock` 并立即以 `(1 - t)^2.2` gamma 曲线在 `150 ms` 内平滑压暗至 `0`（不覆盖非零亮度缓存），确认锁屏进入 `secure: true` 后再执行一次 DPMS 禁用；双击/电源键熄屏默认先保持 DPMS-off `15 s` 缓冲窗口（`TB323FU_SUSPEND_DELAY_S`）再挂起到 `s2idle`，期间双击可在 `~200–300 ms` 内无延迟秒亮（`sleep-now` 可立即挂起）。
  - 亮屏先取消挂起定时器、保持背光为 `0` 并立即启用 DPMS，并行核验锁屏（防止闪现桌面），静置 `45 ms` 等待首帧提交后以 `(1 - (1 - t)^2.0)^1.8` 在 `180 ms` 内渐亮至保存亮度（最低保底 `max(120, 3%)`）。
  - `hypr-tablet.lua` 关闭 `misc.mouse_move_enables_dpms`、`misc.key_press_enables_dpms` 与 `fadeDpms`，消除双写 DPMS 导致的闪烁。
- **双击熄屏与双击亮屏**：
  - 双击亮屏：深度 `s2idle` 由 `NVTCapacitiveWakeGesture`（`KEY_WAKEUP` -> `XF86WakeUp`）硬件唤醒；仅 DPMS 关屏（含 `15 s` 缓冲窗）时由被动监听 `NVTCapacitiveTouchScreen`（无 `EVIOCGRAB`）的 `tb323fu-doubletap.service` 在第二下**落指瞬间**直接以 `user`/`group`/`extra_groups` 启动 `tb323fu-screen-power wake`（零 `runuser` PAM 开销）。
  - 双击熄屏：通过 `tb323fu-apply-omarchy-touch` 修补桌面 `Background.qml`、状态栏空白处 `Bar.qml` 及锁屏背景 `LockView.qml`，使用面向触控的 `onPressed` 双击判定（`<= 380 ms` 间隔、`<= 56 px` 逻辑漂移，第二下落指即触发 `tb323fu-screen-power sleep`），并把锁屏空闲熄屏时间调整为 `12 s`。
- **原生 120 FPS 旋转动画插件（`tools/rotanim/tb323fu-rotanim.cpp` + `tools/build-rotanim.sh`）**：通过 Hyprland 0.57.2 的 `Event::bus()->m_events.render.{pre,stage}` 在 `RENDER_LAST_MOMENT` 入队自定义 `CRotAnimPassElement`（`EK_CUSTOM`、`undiscardable`、`disableSimplification`），确保在 `CRenderPass::render()` **末尾**覆盖所有窗口与图层绘制；旋转前保留全分辨率 `mainFB` 快照，按背景/状态栏重排就绪情况智能保持 `110–360 ms`，再按 Android 曲线（`283 ms` / `383 ms` `(0.2, 0, 0, 1)` 旋转 + `130 ms` `(0.57, 0, 0.71, 0.43)` 淡出）完成交叉渐变；同时修补 `BackgroundMedia.qml` 保留 `heldDecodeSize` 与 `retainWhileLoading: true` 防止壁纸闪黑。
- **官方电池插件修复（`omarchy-battery-status` 幂等补丁）**：针对 `qcom-battmgr-bat` 的 `power_now=0`、空 `charge_full`/`charge_full_design` 问题，改用 `current_now * voltage_now` 实时功率，按 `charge_counter / percentage` 与标称电压（`voltage_max >= 4.45V` 取 `3.89V`）推算 `Wh` 容量及剩余时间，支持 `USB`/`Wireless` 充电器在线检测（跳过 `scope=Device`），并回退读取 `state_of_health` 作为健康度。

## 9. 静态功耗分析与已落地优化

实机纯电池静置对照（未插电，电量 `62–63%`，亮度 `532/4095 ≈ 13%`，`power-saver` 档位）：

- **基线与物理下限**：Chrome 静态页前台时为 **`2.02 W`**；切至空白桌面稳定进入动态 `30 Hz`（`msm.idle_refresh_policy=2`）后降至 **`1.92 W`**（`msm_mdss` `8.2 → 0.0/s`、`gpu-irq` `10.8 → 0.3/s`）。将背光从 `532` 降至 `120` 时功耗由 `1.974 W` 降至 **`1.576 W`**（差值 `~0.40 W`），说明 8.8 英寸 `3040×1904` LTPS 面板背光与显示管线是主要静态构成，且 `cpuidle_psci_domain.allow_cluster_off=0` 为上游防运行时重启稳定性补丁，不可移除。
- **Wi-Fi 7 电池态节能**：`tb323fu-apply-omarchy-touch` 幂等修补 `/usr/bin/omarchy-network-wifi-powersave`，将本机 `ath12k_wifi7_pci:0x17cb:0x110e` 加入电池态白名单（实测 `power_save on` 下 ping 网关 `2.6–5.3 ms`、均值 `3.53 ms`、0% 丢包）。
- **零轮询事件驱动 `tb323fu-osk-watcher`**：改用 `udevadm monitor --udev --subsystem-match=input` 与纯 shell 大小写匹配，彻底消除原每 2 秒遍历 `/sys/class/input` 并反复 `fork tr` 的开销（唤醒由 `14.6–18.1 ctx/s` 降至 **`0.0 ctx/s`**）。
- **锁方向 / 熄屏释放加速度计**：`tb323fu-hypr-autorotate` 仅在未锁方向且屏幕点亮时持有 `ClaimAccelerometer()`；`tb323fu-autorotate-toggle`（锁定与解锁两端）和 `tb323fu-screen-power`（熄屏与亮屏）通过 `SIGUSR1` 触发释放/重订阅。实测释放后 `iio-sensor-proxy` 由 **`29.8 → 0.0 ctx/s`**、`ipcc_0` 由 **`65.6 → 25.1/s`**、`smp2p-adsp` 由 **`10.0 → 0.0/s`**。
- **显示降刷、合成与频限**：`hypr-tablet.lua` 关闭不透明主题下无收益的 `decoration.blur.enabled`；`/etc/modprobe.d/99-tb323fu-usb-autosuspend.conf` 将 `usbcore.autosuspend` 由桌面默认 `-1` 覆写为 `2`；实机 `tb323fu-helperd` 启用 `refresh idle 500 1500` 与 `power-saver` CPU 上限（小核 `384..1900 MHz`、大核 `768..2400 MHz`）。未在无连接时强制关闭 USB developer gadget（`tb323fu-ctl usb dev off` 未能使 `a600000.usb` / `88e8000.phy` 挂起，保持调试可用）。

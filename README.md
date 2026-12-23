# omarchy-y700-gen5

面向 **联想拯救者 Y700 第五代（TB323FU / SM8850 `kaanapali` / `baldur`）** 的 **Omarchy 4.6.2（Arch Linux ARM `aarch64` + Hyprland 0.57.2 + Quickshell）** 平板适配与 rootfs 构建项目。

> **实机状态**：已在 **Lenovo Legion Y700 Gen 5（TB323FU，16 GB / 512 GB，SM8850 `kaanapali` / `baldur`）** 上与 Android 双系统并存于内部 UFS 实机验证（Omarchy 4.6.2 `aarch64`、Hyprland 0.57.2 + Quickshell、内核 `7.3.0-tb323fu-t72`）。

## 架构与上游分工

| 层面 | 采用方案 | 说明 |
| :--- | :--- | :--- |
| 内核 / 硬件驱动 / 双系统引导 | **[tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)**（`kernel-t72` + `helper-v0.4.14`） | 免解 BL（`efisp` GBL）+ `boot_a`/`boot_b` + `PARTLABEL` 多系统引导；不复用 `erhai` 的 `fastbootd`、AVB 三件套或 `erhai-switch` |
| 桌面环境 / 包装配 | **[omarchy-oppo-pad-4-pro](https://github.com/Raiden-MeixElysia/omarchy-oppo-pad-4-pro)** 思路 + 官方 `omarchy-4.6.2-1` | 默认 `global` 区域（可选 `--region cn`），`pkgs.omarchy.org/stable/aarch64` 与 `arm-stable-mirror.omarchy.org` 优先（`.cn` 兜底），`omarchy-provision-user --first-install`、`greetd` 自动登录、`hypr-tablet.lua` |
| 平板交互与细节 | **[Y700-Next](https://github.com/bobsixsixsix-boop/Y700-Next)** 实机经验 | 亮屏方向 `undefined` 过滤防抖、Chrome 触控与 Wayland IME 单命令包装、平板快捷控制中心（OSK、旋转锁、刷新率、性能、旁路充电、双击亮屏、手电筒、切回 Android） |
| 触控手势与窗口控制 | **[horriblename/hyprgrass](https://github.com/horriblename/hyprgrass)**（`hl-0.57.0`）+ **[WayfireWM/wf-touch](https://github.com/WayfireWM/wf-touch)** | 原生 Hyprland 0.57.2 多指/边缘触控手势（保留单指原生滚动，不加载 `hypr-osk`），边缘滑动实时调节亮度/音量 |
| 触控虚拟键盘与中文输入 | 自研 `tb323fu-fcitx5-osk` + **[fcitx5](https://github.com/fcitx/fcitx5)** / **[fcitx5-rime](https://github.com/fcitx/fcitx5-rime)** | 原生 Wayland Overlay 键盘（GTK4 + `gtk4-layer-shell`），支持底部全宽 / 可拖动缩放悬浮小键盘、`wtype` 组合键与万象拼音（`rime-wanxiang`） |

## 与 OPPO Pad 4 Pro（`erhai`）的关键差异

- **SoC 与面板**：SM8850（`kaanapali` / Adreno 840）+ `1904×3040`（竖屏原生双 DSI）最高 165 Hz（Linux 下暴露 `90 / 120 / 144 / 164 Hz`），而非 `erhai` 的 SM8750 + `3392×2400`。
- **音频与安全**：双扬声器 `AW882xx`（需保持用户级 `tb323fu-speaker-gain` 与 PipeWire 保护滤波链运行），而非 6 扬声器方案。
- **引导与切系统**：使用 `tb323fu-linux` 的 `boot_a`（Linux）/ `boot_b`（Android 备份）+ `back-to-android` / `tb323fu-ctl android --yes`，不改 `recovery` / `vbmeta` / `dtbo` / `vendor_boot` / `super`。
- **电源管理**：使用 `tb323fu-helperd`，排除冲突的 `omarchy-power-profiles-daemon`。

## 目录结构

```text
├── docs/
│   ├── ADAPTATION.md                       # 硬件、输入法、电源与桌面适配技术说明
│   └── FLASHING.md                         # 安装、双系统与 _a 槽位注意事项
├── packaging/
│   ├── omarchy-desktop/source.json         # Omarchy 4.6.2 aarch64 软件源与包清单
│   └── tb323fu-omarchy-support/            # 平板适配独立 Arch 包
│       ├── PKGBUILD
│       ├── tb323fu-omarchy-support.install
│       └── tree/
│           ├── etc/                        # usb0 DHCP、NM unmanaged、hypridle、显示/Chrome 配置
│           └── usr/
│               ├── bin/                    # tb323fu-fcitx5-osk、自动旋转、刷新率、电源键、idle-action、Chrome 包装等
│               ├── lib/systemd/system-sleep/ # tb323fu-resume-stamp 同步唤醒时间戳钩子
│               └── share/                  # hypr-tablet.lua、.desktop、Quickshell 插件
├── tools/
│   ├── build-hyprgrass.sh                  # 构建固定提交的 hyprgrass-0.57 插件（含 wf-touch）
│   ├── build-support-pkg.sh                # 一键构建 tb323fu-omarchy-support .pkg.tar.zst
│   ├── build-omarchy-rootfs.sh             # 构建 TB323FU Omarchy 4.6.2 aarch64 rootfs
│   ├── check-tablet.sh                     # 宿主机与平板只读预检
│   └── tb323fu-distro-omarchy.sh           # 供 tb323fu-linux install.sh 调用的自定义模块
└── tests/
    └── test_tablet_tools.py                # 离线单元测试（配置、OSK、电源防抖、脚本逻辑、冲突包检查）
```

## 已实机验证的平板适配特性

- **原生 Wayland Overlay 虚拟键盘（`tb323fu-fcitx5-osk`）**：基于 GTK4 + `Gtk4LayerShell`（`Layer.OVERLAY` + `KeyboardMode.NONE` + `set_focusable(False)`），重新显示时自动置顶到 Omarchy 全屏 `omarchy-keyboard-panel` 上方，点击输入 Wi-Fi 密码不会误关弹窗。支持 **`浮` / `底`** 一键切换底部全宽与圆角悬浮小键盘（`⠿` 拖动、`−`/`+` 调节宽度 `340–860px`、自动切换紧凑/迷你密度）。悬浮模式采用**静止全屏透明舞台（`Gtk.Fixed` + `exclusive_zone = -1`）+ `cairo.Region` 点击穿透遮罩**，避免移动图层本身产生拖动正反馈“乱吸边”与底边裁切，并按横屏/竖屏分别记忆位置与宽度至 `~/.config/tb323fu/osk.json`。通过 Fcitx5 `VirtualKeyboard1` D-Bus 协议工作（配合 `waylandim.conf` 的 `PreferKeyEvent=False` 提交大写与符号，`Ctrl`/`Alt` 组合键通过 `wtype` 发送），内置 ABC / 符号 / Fn 三页与退格长按连发，支持 Fcitx5 拼音与 `fcitx5-rime`（含万象拼音 `rime-wanxiang` + `.gram` 语法模型）。
- **Quickshell 顶栏插件 `tb323fu.tablet-controls`**：按需调用 `tb323fu-ctl --json status`（未展开时不启动轮询定时器），顶部内置「窗口操作」四键（应用、浮动、全屏、关闭），并集成屏幕键盘开关、旋转锁、刷新率（`90 / 120 / 144 / 164 Hz`）、性能模式、相机背灯 `aw22127` 五档模式、旁路充电、双击亮屏（`spi0.0`）、手电筒（`white:flash`）、`tb323fu-settings` 快捷入口以及二次确认切回 Android。
- **原生触控手势（`hyprgrass-0.57` + `tb323fu-hyprgrass-extras.lua`）**：当 `/usr/lib/tb323fu-omarchy/hyprgrass.so` 存在时由 `hypr-tablet.lua` 自动加载（保留浏览器/应用原生单指滚动，不加载 `hypr-osk`），并让 `tb323fu-touch-gestures`（`lisgd` 兜底）自动退出避免重复触发：
  - **工作区切换**：三指左右滑 / 底部边缘左右滑
  - **边缘快捷**：底部单指上滑（屏幕键盘）、底部双指上滑（应用抽屉）、顶部下拉（Omarchy 菜单）
  - **边缘无极调节**（非阻塞异步执行，上滑增大 / 下滑减小）：左侧边缘上下滑（亮度）、右侧边缘上下滑（音量）
  - **三指操作**：上滑（应用抽屉）、下滑（最小化到 Dock）、轻点（切换浮动并显示 `hyprbars` 标题栏按钮）、长按（拖动窗口）
  - **四指操作**：轻点（切换悬浮虚拟触控板）、下滑（关闭窗口）、上滑（全屏）、左右滑（移至相邻工作区）
- **双指轻点右键与悬浮虚拟触控板（解决无鼠标 Hover / 精确操作）**：
  - `tb323fu-two-finger-rightclick`：被动读取触控屏（不抢占 `EVIOCGRAB`），按当前旋转角度变换坐标后注入绝对右键；自动跳过浏览器（保留原生双指右键）以及正在显示的虚拟键盘 / 触控板区域。
  - `tb323fu-trackpad-injector` + `trackpad/shell.qml`（四指轻点 / 顶栏「虚拟触控板」/ `SUPER+SHIFT+T`）：打开期间通过 `EVIOCGRAB` + `tb323fu-touch-passthrough` 将触控板区域设为**真正的内核级桌面死区**（面板本身 `mask: Region {}` 仅作显示），板内触摸永不传给 Hyprland，彻底避免多次接力移动或点击按钮时指针被重置回触控板；关闭或断连时立即解除独占。通过 `/run/tb323fu-trackpad.sock`（`0600` + `SO_PEERCRED`）注入真实相对鼠标移动与滚动，支持 **单指接力移动触发 Hover**、单指轻点左键、双击按住拖选、双指滚动/右键、三指中键，底部自带「左键 / 拖住 / 右键 / 中键」按钮与右下角缩放手柄。
- **自动旋转（`tb323fu-hypr-autorotate`）**：适配 Hyprland 0.57.2 Lua IPC（`hyprctl eval`），实机确认四向映射（`normal=0`、`left-up=1`、`bottom-up=2`、`right-up=3`），支持唤醒瞬间 `undefined` 过滤、`350 ms` 防抖、`iio-sensor-proxy 3.9` 启动竞态防卡死与自愈、通过 `fcntl.flock` 探测 `omarchy-monitor-modeless.lock` 恢复锁以及监听 `configreloaded` 自动恢复旋转方向；当竖屏逻辑宽度小于 `760px`（`PORTRAIT_COMPACT_BAR=1`）时自动将顶栏切换为精简布局防止模块重叠，切回横屏自动无损还原完整布局；快捷键 `SUPER+SHIFT+R` 锁定方向。
- **电源键与自动熄屏 / 休眠（`hypridle` + `tb323fu-idle-action` + `tb323fu-power-button` + `tb323fu-resume-stamp`）**：空闲 `120s` 调暗 → `180s` 关闭屏幕（DPMS off）→ `300s` 进入 `s2idle` 休眠，并实时尊重 Omarchy「禁止休眠（`stay-awake`）」开关及应用防休眠抑制器；短按电源键在熄屏与亮屏间切换，通过 `systemd-sleep` `post` 钩子 + `hypridle` `after_sleep_cmd` + 单调时钟三重防抖避免唤醒按键立刻再次熄屏。
- **USB 网卡直连（`usb0`）**：通过 `systemd-networkd` 在 `192.168.7.2/24` 提供 DHCP（`EmitDNS=no`、`EmitRouter=no`，NetworkManager 设为 unmanaged），即插即用 SSH 维护与救援。
- **`hypr-tablet.lua` 与 Chrome 触控包装**：默认 `scale = 2`、绑定触控与手写笔到 `DSI-1`；快捷键 `SUPER+SHIFT+K`（屏幕键盘）、`SUPER+SHIFT+R`（旋转锁）、`SUPER+SHIFT+F`（刷新率切换）；`/usr/bin/tb323fu-google-chrome` 注入 Wayland 原生、触控事件与 Wayland IME 参数，支持在 `/etc/tb323fu/chrome.conf` 按需开启 `FD_MESA_DEBUG=flush` 或 VA-API。

## 快速开始（本机构建与校验）

> 以下命令采用 **fish** 兼容写法。

```fish
# 1. 只读检查宿主机环境（连机检查时去掉 --host-only）
./tools/check-tablet.sh --host-only

# 2. 构建平板适配包到 build/pkgs/
./tools/build-support-pkg.sh

# 3. 运行离线单元测试
python3 -m unittest discover -s tests -v

# 4. 校验 Quickshell 插件 manifest
omarchy plugin validate packaging/tb323fu-omarchy-support/tree/usr/share/tb323fu-omarchy/plugins/tb323fu.tablet-controls
```

实际制作 rootfs 与部署流程见 [docs/FLASHING.md](docs/FLASHING.md) 和 [docs/ADAPTATION.md](docs/ADAPTATION.md)。

## 已知限制与可选组件

- **`hexagonrpcd`（传感器 DSP）**：Arch Linux ARM 官方仓库未打包，构建脚本支持通过 `--hexagonrpcd-from` 或 `--hexagonrpcd-deb` 注入 Debian arm64 产物；未注入时自动旋转无法获取加速度计读数。
- **双系统 `_a` 槽位要求**：上游 `tb323fu-linux` 的 `install.sh` 要求 Android 位于 `_a` 槽，详见 [docs/FLASHING.md](docs/FLASHING.md)。
- **万象拼音词库（可选）**：`source.json` 已包含 `fcitx5-rime`，万象词库（`rime-wanxiang` + `wanxiang-lts-zh-hans.gram`）与 Rime 用户配置需按个人方案在用户空间部署。
- **触控手势（可选）**：运行 `./tools/build-hyprgrass.sh` 在设备端构建 `/usr/lib/tb323fu-omarchy/hyprgrass.so`（需要 `meson`、`ninja`、`glm`）；未安装 `hyprgrass.so` 时，`tb323fu-touch-gestures` 保留 `lisgd` 兜底并在未安装 `lisgd` 时优雅退出。

## 致谢（Acknowledgements）

感谢以下开源项目与作者为本项目提供了内核、引导、桌面、输入法与平板交互基础：

- **[joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)** — TB323FU 主线 Linux 内核（`kernel-t72`）、免解 BL（`efisp` GBL）双系统引导、`tb323fu-platform`、`tb323fu-helperd` / `tb323fu-ctl`、`AW882xx` 扬声器保护链、`back-to-android` 与 Arch rootfs / 发行版安装器架构。
- **[Raiden-MeixElysia/omarchy-oppo-pad-4-pro](https://github.com/Raiden-MeixElysia/omarchy-oppo-pad-4-pro)** — Omarchy `aarch64` 镜像装配流水线、`zh-CN`/`cn` 预置、`greetd` 自动登录、无侵入 `hypr-tablet.lua` 及 Chrome Wayland 包装模式。
- **[bobsixsixsix-boop/Y700-Next](https://github.com/bobsixsixsix-boop/Y700-Next)** — Y700 第五代实机 Linux 交互经验（`iio-sensor-proxy` 唤醒 `undefined` 方向防抖、Chrome 触控/IME 参数、平板快捷控制中心设计）。
- **[omacom/omarchy](https://github.com/omacom/omarchy)** — Omarchy 4.6.2 `aarch64` 桌面发行版、Hyprland Lua 配置框架与 Quickshell 插件系统。
- **[fcitx/fcitx5](https://github.com/fcitx/fcitx5)**、**[fcitx/fcitx5-rime](https://github.com/fcitx/fcitx5-rime)**、**[rime/librime](https://github.com/rime/librime)**、**[amzxyz/rime_wanxiang](https://github.com/amzxyz/rime_wanxiang)** 与 **[amzxyz/RIME-LMDG](https://github.com/amzxyz/RIME-LMDG)** — Fcitx5 Wayland 输入法（`zwp_input_method_v2`）、`VirtualKeyboard1` D-Bus 协议、Rime 引擎以及万象拼音词库与语法模型。
- **[wmww/gtk4-layer-shell](https://github.com/wmww/gtk4-layer-shell)** 与 **[atx/wtype](https://github.com/atx/wtype)** — 为 `tb323fu-fcitx5-osk` 提供 Wayland `wlr-layer-shell` Overlay 绑定与 `zwp_virtual_keyboard_v1` 组合键发送能力。
- **[hyprwm/Hyprland](https://github.com/hyprwm/Hyprland)**、**[hyprwm/hypridle](https://github.com/hyprwm/hypridle)**、**[quickshell-mirror/quickshell](https://github.com/quickshell-mirror/quickshell)** 与 **[Arch Linux ARM](https://archlinuxarm.org/)** — Wayland 合成器、空闲守护进程、Shell 框架与 `aarch64` 基础系统。
- **[javon27/omarchy-surface-touch](https://github.com/javon27/omarchy-surface-touch)** 与 **[andreiyurik/omarchy-tablet-mode](https://github.com/andreiyurik/omarchy-tablet-mode)** — 参考了 Hyprland 运行时屏幕几何读取、`omarchy-monitor-modeless.lock` 避让、`configreloaded` 旋转保持以及 Overlay 悬浮面板绝对坐标拖动防漂移思路。
- **[horriblename/hyprgrass](https://github.com/horriblename/hyprgrass)**（`hl-0.57.0`）、**[WayfireWM/wf-touch](https://github.com/WayfireWM/wf-touch)** 与 **[ekollof/omarchy-osk](https://github.com/ekollof/omarchy-osk)**（`vendor/hyprgrass-0.57` 固定版本） — Hyprland 0.57.2 原生多指/边缘触控手势引擎与实时亮度/音量手势接口参考。
- **[miner7222/gbl_root_baldur](https://github.com/miner7222/gbl_root_baldur)** 与 **LTBox** — `baldur` 平台的免解 BL GBL Root 与 EDL 备份/恢复工具。

## 许可

本项目自身代码默认以 **MIT** 许可发布（见 [LICENSE](LICENSE)）；引用或借鉴的上游项目见 [NOTICE.md](NOTICE.md)。

# omarchy-y700-gen5

面向 **联想拯救者 Y700 第五代（TB323FU / SM8850 `kaanapali` / `baldur`）** 的 **Omarchy 4.6.2（Arch Linux ARM `aarch64` + Hyprland 0.57.2 + Quickshell）** 平板适配与 rootfs 构建项目。

> **状态声明**：本项目为**纯本地开发仓库（尚无远端仓库）**。当前阶段已完成适配包、Quickshell 平板控制插件、rootfs 构建脚本、自定义 distro 模块、预检脚本与离线单元测试；**尚未在平板实机上完成构建与启动验证**。

## 架构与上游分工

| 层面 | 采用方案 | 说明 |
| :--- | :--- | :--- |
| 内核 / 硬件驱动 / 双系统引导 | **[tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)**（`kernel-t72` + `helper-v0.4.14`） | 免解 BL（`efisp` GBL）+ `boot_a`/`boot_b` + `PARTLABEL` 多系统引导；严禁照搬 `erhai` 的 `fastbootd`/AVB 三件套/`erhai-switch` |
| 桌面环境 / 包装配 | **[omarchy-oppo-pad-4-pro](https://github.com/Raiden-MeixElysia/omarchy-oppo-pad-4-pro)** 思路 + 官方 `omarchy-4.6.2-1` | `pkgs.omarchy.cn/stable/aarch64`、`arm-stable-mirror.omarchy.cn`、`zh-CN`/`cn` 预置、`omarchy-provision-user --first-install`、`greetd` 自动登录、`hypr-tablet.lua` |
| 平板交互与细节 | **[Y700-Next](https://github.com/bobsixsixsix-boop/Y700-Next)** 实机经验 | 亮屏方向 `undefined` 过滤防抖、Chrome 触控与 Wayland IME 单命令包装、平板快捷控制中心（OSK、旋转锁、刷新率、性能、旁路充电、双击亮屏、手电筒、切回 Android） |

## 与 OPPO Pad 4 Pro（`erhai`）的关键差异

- **SoC 与面板**：SM8850（`kaanapali` / Adreno 840）+ `1904×3040`（竖屏原生双 DSI）最高 165 Hz（Linux 下暴露 `90 / 120 / 144 / 164 Hz`），而非 `erhai` 的 SM8750 + `3392×2400`。
- **音频与安全**：双扬声器 `AW882xx`（需保持用户级 `tb323fu-speaker-gain` 与 PipeWire 保护滤波链运行），而非 6 扬声器方案。
- **引导与切系统**：使用 `tb323fu-linux` 的 `boot_a`（Linux）/ `boot_b`（Android 备份）+ `back-to-android` / `tb323fu-ctl android --yes`，不改 `recovery` / `vbmeta` / `dtbo` / `vendor_boot` / `super`。
- **电源管理**：使用 `tb323fu-helperd`，排除冲突的 `omarchy-power-profiles-daemon`。

## 目录结构

```text
├── docs/
│   ├── ADAPTATION.md                       # 硬件与桌面适配技术说明
│   └── FLASHING.md                         # 安装、双系统与当前 _b 槽位注意事项
├── packaging/
│   ├── omarchy-desktop/source.json         # Omarchy 4.6.2 aarch64 软件源与包清单
│   └── tb323fu-omarchy-support/            # 平板适配 Split/独立 Arch 包
│       ├── PKGBUILD
│       ├── tb323fu-omarchy-support.install
│       └── tree/                           # 配置、Hyprland Lua、脚本、desktop、Quickshell 插件
├── tools/
│   ├── build-support-pkg.sh                # 一键构建 tb323fu-omarchy-support .pkg.tar.zst
│   ├── build-omarchy-rootfs.sh             # 构建 TB323FU Omarchy 4.6.2 aarch64 rootfs
│   ├── check-tablet.sh                     # 宿主机与平板只读预检
│   └── tb323fu-distro-omarchy.sh           # 供 tb323fu-linux install.sh 调用的自定义模块
└── tests/
    └── test_tablet_tools.py                # 离线单元测试（配置、脚本逻辑、冲突包检查）
```

## 平板操作特性

- **`hypr-tablet.lua`**：默认 `scale = 2`、可调横屏 `transform`、将触控与手写笔输出绑定到 `DSI-1`；快捷键 `SUPER+SHIFT+K`（屏幕键盘）、`SUPER+SHIFT+R`（旋转锁）、`SUPER+SHIFT+F`（刷新率切换）。
- **Quickshell 顶栏插件 `tb323fu.tablet-controls`**：一键切换屏幕键盘、旋转锁、刷新率、性能模式、旁路充电、双击亮屏、手电筒，以及二次确认切回 Android；未展开时不启动轮询定时器。
- **自动旋转与屏幕键盘**：`tb323fu-hypr-autorotate` 订阅 `iio-sensor-proxy`（支持 `350 ms` 防抖与过滤唤醒瞬间 `undefined`）；`tb323fu-osk-watcher` 在插拔外接物理键盘时自动收起/恢复 `squeekboard`；可选 `tb323fu-touch-gestures`（需另装 `lisgd`）提供边缘/三指触控手势。
- **Chrome 触控包装**：`/usr/bin/tb323fu-google-chrome` 注入 Wayland 原生、触控事件与 Wayland IME 参数，支持在 `/etc/tb323fu/chrome.conf` 按需启用 `FD_MESA_DEBUG=flush` 或 VA-API。

## 快速开始（本机构建与校验）

> 当前用户的 shell 为 **fish**，以下命令采用 fish 兼容写法。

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

## 已知限制与待实机验证项

- **默认横屏 `transform` 值（`1` vs `3`）**：`1904×3040` 竖屏原生面板在 Linux 实机首次启动时需确认正向横屏对应 `1` 还是 `3`（修改 `/etc/tb323fu/tablet-display.conf` 即可，无需重编）。
- **`hexagonrpcd`（传感器 DSP）**：Arch Linux ARM 官方仓库未打包，构建脚本支持通过 `--hexagonrpcd-from` 或 `--hexagonrpcd-deb` 注入 Debian arm64 产物；未注入时自动旋转将无法获取加速度计读数。
- **当前平板活跃槽位为 `_b`**：上游 `tb323fu-linux` 的 `install.sh` 强制要求 Android 位于 `_a` 槽，详情与风险说明见 [docs/FLASHING.md](docs/FLASHING.md)。
- **未实机验证**：rootfs 实际 chroot 安装、首启、Adreno 840 渲染（是否需要 `FD_MESA_DEBUG=flush`）、`lisgd` 触摸手势与 Quickshell 插件在 Wayland 下的视觉渲染均待实机验证。

## 许可

本项目自身代码默认以 **MIT** 许可发布（见 [LICENSE](LICENSE)）；引用或借鉴的上游项目见 [NOTICE.md](NOTICE.md)。

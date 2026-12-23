# NOTICE

本项目 `omarchy-y700-gen5`（默认 MIT 许可，见 [LICENSE](LICENSE)）在设计与实现中参考或复用了以下上游开源项目的思路、接口与工程规范：

1. **[joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)**（MIT / GPL-3.0-or-later / GPL-2.0-only / BSD-3-Clause）
   - 提供了 TB323FU（`baldur` / SM8850）主线内核（如 `kernel-t72`）、免解 BL（locked-BL `efisp` GBL）双系统引导方案、`tb323fu-platform`、`tb323fu-helperd` / `tb323fu-ctl`（`helper-v0.4.14`）、`back-to-android`、Arch rootfs 构建规范以及 `tools/install/distros/` 自定义发行版模块接口。
   - 本仓库不分发任何专有固件、内核镜像或设备授权文件。

2. **[Raiden-MeixElysia/omarchy-oppo-pad-4-pro](https://github.com/Raiden-MeixElysia/omarchy-oppo-pad-4-pro)**（GPL-2.0-only）
   - 参考了 Omarchy `aarch64` 官方源（`pkgs.omarchy.cn` 与 `arm-stable-mirror.omarchy.cn`）装配流程、`zh-CN`/`cn` 预置、`omarchy-provision-user --first-install`、`greetd` 自动登录、`hypr-tablet.lua` 无侵入挂载、自动旋转/屏幕键盘辅助脚本思路及 Chrome 单命令包装器结构。
   - **未复用**其 OPPO Pad 4 Pro（`erhai` / SM8750）专用硬件脚本、`fastbootd` 分区方案、`erhai-switch`、AVB 三件套重签或 6 扬声器音频配置。

3. **[bobsixsixsix-boop/Y700-Next](https://github.com/bobsixsixsix-boop/Y700-Next)**（按仓库各文件声明）
   - 吸收了 TB323FU 实机平板交互经验：亮屏初期过滤 `SensorProxy` 的 `undefined` 方向读数防抖、Chrome 触控与 Wayland IME 启动参数注入、平板控制中心常见开关组合（OSK、旋转锁、刷新率、旁路充电、双击亮屏、手电筒、切回 Android）。

4. **[omacom/omarchy](https://github.com/omacom/omarchy)**
   - Omarchy 4.6.2 `aarch64` 桌面发行版、Hyprland Lua 配置框架与 Quickshell 插件接口。

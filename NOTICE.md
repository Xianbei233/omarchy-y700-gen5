# NOTICE

本项目 `omarchy-y700-gen5`（默认 MIT 许可，见 [LICENSE](LICENSE)）在设计与实现中参考、依赖或致谢以下上游开源项目与工具：

1. **[joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux)**（MIT / GPL-3.0-or-later / GPL-2.0-only / BSD-3-Clause）
   - 提供了 TB323FU（`baldur` / SM8850）主线内核（如 `kernel-t72`）、免解 BL（locked-BL `efisp` GBL）双系统引导方案、`tb323fu-platform`、`tb323fu-helperd` / `tb323fu-ctl`（`helper-v0.4.14`）、`AW882xx` 扬声器保护链、`back-to-android`、Arch rootfs 构建规范以及 `tools/install/distros/` 自定义发行版模块接口。
   - 本仓库不分发任何专有固件、内核镜像或设备授权文件。

2. **[Raiden-MeixElysia/omarchy-oppo-pad-4-pro](https://github.com/Raiden-MeixElysia/omarchy-oppo-pad-4-pro)**（GPL-2.0-only）
   - 参考了 Omarchy `aarch64` 官方源（`pkgs.omarchy.org` 与 `arm-stable-mirror.omarchy.org`，支持 `.cn` 兜底与可选 `--region cn`）装配流程、`omarchy-provision-user --first-install`、`greetd` 自动登录、`hypr-tablet.lua` 无侵入挂载、自动旋转/屏幕键盘辅助脚本思路及 Chrome 单命令包装器结构。
   - **未复用**其 OPPO Pad 4 Pro（`erhai` / SM8750）专用硬件脚本、`fastbootd` 分区方案、`erhai-switch`、AVB 三件套重签或 6 扬声器音频配置。

3. **[bobsixsixsix-boop/Y700-Next](https://github.com/bobsixsixsix-boop/Y700-Next)**（按仓库各文件声明）
   - 吸收了 TB323FU 实机平板交互经验：亮屏初期过滤 `SensorProxy` 的 `undefined` 方向读数防抖、Chrome 触控与 Wayland IME 启动参数注入、平板控制中心常见开关组合（OSK、旋转锁、刷新率、旁路充电、双击亮屏、手电筒、切回 Android）。

4. **[omacom/omarchy](https://github.com/omacom/omarchy)**
   - Omarchy 4.6.2 `aarch64` 桌面发行版、Hyprland Lua 配置框架与 Quickshell 插件接口。

5. **[fcitx/fcitx5](https://github.com/fcitx/fcitx5)**、**[fcitx/fcitx5-rime](https://github.com/fcitx/fcitx5-rime)**、**[rime/librime](https://github.com/rime/librime)**、**[amzxyz/rime_wanxiang](https://github.com/amzxyz/rime_wanxiang)** 与 **[amzxyz/RIME-LMDG](https://github.com/amzxyz/RIME-LMDG)**
   - 提供 Wayland `zwp_input_method_v2` 输入法框架、`VirtualKeyboard1` D-Bus 协议、Rime 引擎、万象拼音词库与 `.gram` 语法模型（均不随本仓分发）。

6. **[wmww/gtk4-layer-shell](https://github.com/wmww/gtk4-layer-shell)** 与 **[atx/wtype](https://github.com/atx/wtype)**
   - 为自研虚拟键盘 `tb323fu-fcitx5-osk` 提供 GTK4 `wlr-layer-shell` Overlay 层绑定以及 `zwp_virtual_keyboard_v1` 修饰键组合发送能力。

7. **[hyprwm/Hyprland](https://github.com/hyprwm/Hyprland)**、**[hyprwm/hypridle](https://github.com/hyprwm/hypridle)**、**[quickshell-mirror/quickshell](https://github.com/quickshell-mirror/quickshell)** 与 **[Arch Linux ARM](https://archlinuxarm.org/)**
   - 提供 Wayland 合成器、空闲守护进程、Quickshell 桌面框架与 `aarch64` 基础系统。

8. **[horriblename/hyprgrass](https://github.com/horriblename/hyprgrass)**（`hl-0.57.0`，commit `8ca1af717d5b4ea1215a781df52bcef02d7b15e6`）、**[WayfireWM/wf-touch](https://github.com/WayfireWM/wf-touch)**（commit `8974eb0f6a65464b63dd03b842795cb441fb6403`）与 **[ekollof/omarchy-osk](https://github.com/ekollof/omarchy-osk)**（`vendor/hyprgrass-0.57` 版本固定）
   - 提供 Hyprland 0.57.2 原生多指与边缘触控手势插件及 Lua 实时手势（亮度/音量）参考实现（本仓库仅提供构建脚本 `tools/build-hyprgrass.sh` 与异步包装 `tb323fu-hyprgrass-extras.lua`，未内置或加载 `hypr-osk`）。

9. **[javon27/omarchy-surface-touch](https://github.com/javon27/omarchy-surface-touch)** 与 **[andreiyurik/omarchy-tablet-mode](https://github.com/andreiyurik/omarchy-tablet-mode)**
   - 参考并适配了 `hyprctl -j monitors` 动态面板几何检测、`omarchy-monitor-modeless.lock` `flock` 避让锁、Hyprland `.socket2.sock` `configreloaded` 后自动恢复方向、双指轻点右键守护进程（增加旋转坐标映射与 OSK/触控板防误触区域）以及悬浮虚拟触控板 `uinput` 注入器与 Quickshell 面板（改用静止全屏舞台 + `mask: Region` 防拖动漂移）。

10. **[miner7222/gbl_root_baldur](https://github.com/miner7222/gbl_root_baldur)** 与 **LTBox**
    - 提供 `baldur` 平台的免解 BL GBL Root 与 EDL 备份/恢复工具（本仓库不分发其二进制产物）。

11. **[omamobile/omamobile](https://github.com/omamobile/omamobile)**（MIT）
    - 拆分并适配了下拉快捷控制中心与通知栏（`tb323fu.quicksettings`）、多任务卡片切换器（`tb323fu.switcher`）、可选的 Chromium 系浏览器长按右键判定逻辑（并入 `tb323fu-two-finger-rightclick`，默认关闭 `CHROMIUM_LONGPRESS=0` 以保留浏览器原生长按选词复制）以及 Omarchy 4.6.2 触屏补丁思路（锁屏内嵌触屏键盘 + PAM 修复、Polkit 虚拟键盘兼容、通知滑动消除与 `forget` IPC、菜单右滑返回、双击熄屏/亮屏与壁纸旋转防闪，见 `tb323fu-apply-omarchy-touch` 与 `tb323fu-doubletap`）；旋转残影交叉渐变动画思路亦参考其 `0002-render-hold-the-last-frame-across-a-rotation` 补丁，但改为独立的 Hyprland 0.57.2 动态插件 `tb323fu-rotanim.so` 实现，无需重编 Hyprland。
    - **未引入** `squeekboard`（保留 Fcitx5 + 万象拼音 OSK）、未引入 `hypr/phone.lua` 强制单窗口最大化规则、也未替换现有桌面状态栏。

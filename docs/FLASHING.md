# TB323FU 安装、双系统与风险说明

> **本仓库当前仅完成项目构建与离线校验，以下刷机步骤尚未在本机平板上执行。任何写入分区的操作前，务必先完成完整 EDL 只读备份。**

## 一、关键前提与风险红线

1. **先备份再动手**：通过 LTBox（`v3.4.0`）在 EDL 9008 模式下做一次完整只读备份，并保存到电脑外置介质上留底。
2. **绝不刷入 Android 17 原厂 `abl.elf`（如 `ROW ZUI 18.5.10.053`）**：
   - 已核验 `TB323FU_ROW_OPEN_USER_Q00037.0_A17_ZUI_18.5.10.053_ST_261123.zip` 的 `abl.elf` 移除了 `efisp`/`gbl` 加载（LTBox 免解 Root 与 `tb323fu-linux` 均会受阻），且 `vbmeta_system.img` 防回滚序号升至 `1793836800`（高于 A16 的 `1788566400`）。
   - 当前平板实读版本为国行 **`ZUXOS_2.0.12.088_ST_260610`（16 GB · 512 GB，Android 16）**，该版本已在 `tb323fu-linux` 已验证兼容列表中（`kernel-t70` 及以上，当前最新为 `kernel-t72`）。
3. **绝不手动往 `efisp` 写 GBL EFI 文件**（如上游 `superturtlee/gbl_root_canoe`）：否则会导致 Google 永久停发远程密钥（Play Integrity 失效、Widevine 掉 L3，unroot 也无法恢复）。必须交由 **LTBox** 自动匹配和校验 `miner7222/gbl_root_baldur`。
4. **只动 `boot_a` 跑 Linux**：不要改写 `recovery`、`dtbo`、`vbmeta`、`vendor_boot`、`super`。
5. **务必保持 OTA 关闭**：OTA 会覆盖 `init_boot`（丢失 Root）并可能覆盖 `boot_b`（丢失切回 Android 的通道），或升到移除 `efisp` 的 A17 ABL。

## 二、重要警告：当前平板活跃槽位为 `_b`

实机 LTBox 仪表盘显示你的平板当前活跃槽位为 **`_b`**。

**而上游 `joonhoekim/tb323fu-linux` 的 `install.sh` 与 `back-to-android` 强依赖 Android 运行在 `_a` 槽**：
- `tools/install/install.sh` 中 `step_tablet` 会直接校验 `[ "$slot" = _a ]`，若为 `_b` 会终止退出；
- `android/back-to-android` 假定 `boot_a` 用于存放当前启动镜像、`boot_b` 用于存放 Android 原厂备份；
- `docs/rooting.md` 指出设备采用 virtual A/B，`super` 中只保留 `_a` 系统分区（注：实机 `_b` 为当前活跃槽位，**动任何引导分区前必须在 LTBox / EDL 中核实 `boot_a`、`boot_b`、`super` 及 `ro.boot.slot_suffix` 的真实状态**）。

`tools/check-tablet.sh` 已内置同样的 `_a` 槽位门禁：检测到 `_b` 时会明确告警并退出非零，绝不继续写入。在解决/确认槽位问题前，不要强行运行 `install.sh` 或向 `boot_a`/`boot_b` 写入任何镜像。

## 三、宿主机准备与离线构建流程

1. **宿主机预检**（需 `qemu-aarch64` binfmt `F` 标志、`bsdtar`、`mkfs.ext4`、`parted`、`makepkg`、`curl`、`gpg`）：
   ```fish
   ./tools/check-tablet.sh --host-only
   ```
2. **构建平板适配包**：
   ```fish
   ./tools/build-support-pkg.sh
   ```
   产物输出到 `build/pkgs/tb323fu-omarchy-support-*.pkg.tar.zst`。
3. **准备上游材料**（不随本仓分发）：
   - `tb323fu-linux` 最新 `kernel-t72` 与 `helper-v0.4.14` 发行包中的 `tb323fu-platform` / `tb323fu-helper` / `tb323fu-settings` `.deb`（或用 `packaging/arch/PKGBUILD` 在 aarch64 上自行编译的 `.pkg.tar.*`）。
   - 从平板 Android `/vendor` 提取的设备固件目录（`ath12k/`、`qcom/`、`qca/`、`novatek/`、`aw882xx_acf.bin`）与 `/etc/tb323fu/` 配置（`bt-address`、`android-boot.sha256` 等，**切勿提交进 git**）。
   - （可选）Debian arm64 的 `hexagonrpcd` 与 `libhexagonrpc` 包/目录（用于传感器与自动旋转）。
4. **构建 Omarchy rootfs（两种方式二选一）**：
   - **方式 A（推荐，与 `tb323fu-linux` 双系统安装器无缝衔接）**：确认平板通过预检后，把自定义发行版模块传给 `tb323fu-linux/tools/install/install.sh`：
     ```fish
     set -gx DISTRO /home/xianbei233/Work/omarchy-y700-gen5/tools/tb323fu-distro-omarchy.sh
     set -gx OMARCHY_SUPPORT_PKG (ls /home/xianbei233/Work/omarchy-y700-gen5/build/pkgs/tb323fu-omarchy-support-*.pkg.tar.zst | tail -n 1)
     /path/to/tb323fu-linux/tools/install/install.sh
     ```
   - **方式 B（单独构建 ext4 镜像或已挂载目录）**：
     ```fish
     sudo ./tools/build-omarchy-rootfs.sh \
       --target /mnt/omarchy-root \
       --user xianbei233 \
       --firmware-from /path/to/vendor-fw \
       --debs-from /path/to/helper-debs \
       --support-pkg (ls ./build/pkgs/tb323fu-omarchy-support-*.pkg.tar.zst | tail -n 1)
     ```
     若构建环境无法直连 GitHub / Arch 源，可临时传入 `http_proxy=http://127.0.0.1:7897` 与 `https_proxy=http://127.0.0.1:7897`（仅作用于当前命令，不修改全局设置）。

## 四、microSD 与内置 UFS 存储

- **推荐 microSD 卡**：GPT 分区名设为 `baldur-root-sd` 或 `tb323fu-omarchy`（`tb323fu-linux` initramfs 会自动扫描识别多系统），不修改平板 `userdata`，保留完整 Android 数据作为救援入口。
- **内置 UFS 存储**：需要缩小 `userdata` 并恢复出厂清数据，风险更高；详见上游 `tb323fu-linux/docs/install-manual.md`。

## 五、双系统切换与紧急恢复

- **Omarchy → Android**：点击顶栏 `tb323fu.tablet-controls` 插件中的「切回 Android」（二次点击确认），或打开应用启动器「Switch to Android」，或执行：
  ```fish
  sudo /usr/local/sbin/back-to-android (cat /etc/tb323fu/android-boot.sha256)
  ```
- **硬件紧急键**：同时按住 **音量上 + 音量下 10 秒**（由 `tb323fu-emergency-key.service` 提供，不依赖桌面）。
- **Android → Omarchy**：打开 KernelSU 管理器中的 `Switch to Linux` 模块执行 Action。
- **无法开机时**：通过高通 EDL 9008 模式用自己的备份恢复 `boot_a`。

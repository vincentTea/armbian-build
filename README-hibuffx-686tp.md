# hibuffx-686tp 分支 — LCKFB TaishanPi RK3566 定制构建

> 本分支基于官方 [armbian/build](https://github.com/armbian/build)（fork 自 `vincentTea/armbian-build`），
> 为 **LCKFB TaishanPi (RK3566) + 6.86" MIPI 触摸屏 + AP6256 WiFi/BLE** 单板提供
> GitHub Actions 一键构建，产物发布到本仓库 Release。
>
> 与旧方案（ophub/amlogic-s9xxx-armbian）的本质区别：
> 内核、u-boot、rootfs 全部由 **armbian/build 从源码编译**，定制内容全部以
> **userpatches**（官方标准机制）承载，可随上游同步维护。

---

## 一、分支布局

```
config/boards/lckfb-tspi-686tp.csc     ← 板级配置（u-boot 主线 v2025.04、BOOT_FDT_FILE、桌面自动登录）
userpatches/
├── kernel/rk35xx-vendor-6.1/
│   ├── dt/rk3566-taishanpi-v10-hibuffx-686tp-ap6256.dts   ← 定制 DTS（自动复制+注册 Makefile）
│   ├── dt/rk3566-taishanpi-v10-hibuffx-686tp-ap6212.dts   ← AP6212 变体 DTS
│   └── 001-gt9xx-xy-reverse.patch                         ← 触摸驱动：x/y-reverse、swap-x-y DT 属性
├── u-boot/v2025.04/board_lckfb-tspi-686tp/
│   └── 0001-configs-add-lckfb-tspi-rk3566-defconfig.patch ← 主线 u-boot 缺该板 defconfig（官方对 lckfb-taishanpi 的补丁副本）
├── linux-rk35xx-vendor.config                             ← 内核配置（6.1 已验证完整配置）
├── overlay/usr/local/bin/bt-init.sh                       ← BLE 时序修复脚本
├── overlay/etc/systemd/system/bt-attach.service
└── customize-image.sh                                     ← 装机定制（gdm3 root 自动登录、跳过首启向导）
scripts/repack-lckfb.sh                                    ← 镜像重组脚本（跳过编译时使用）
.github/workflows/build-lckfb-686tp.yml                    ← 一键构建
```

### 内核定制如何生效（armbian/build 机制）

| 内容 | 存放位置 | 生效方式 |
|---|---|---|
| 定制 DTS | `userpatches/kernel/rk35xx-vendor-6.1/dt/` | `rk35xx-vendor-6.1` 补丁目录的 `0000.patching_config.yaml` 声明了 `dts-directories`，目录内 `.dts` 自动复制到 `arch/arm64/boot/dts/rockchip/` 并自动写入 Makefile |
| 驱动补丁 | `userpatches/kernel/rk35xx-vendor-6.1/*.patch` | 与官方 `patch/kernel/rk35xx-vendor-6.1/` 合并，按序应用 |
| 内核配置 | `userpatches/linux-rk35xx-vendor.config` | **以官方 `config/kernel/linux-rk35xx-vendor.config` 为基座** + 追加 `CONFIG_BT_HCIUART_SERDEV=y`（btattach 行规程需要）。不要使用旧 ophub 内核的完整 config-6.1——那是 SDK 内核配置，开启大量 armbian 分支不存在的驱动（如 `VIDEO_OS04D10`）会导致编译失败；同步上游时重新拷贝官方基座再追加定制行即可 |
| u-boot defconfig | `userpatches/u-boot/v2025.04/board_lckfb-tspi-686tp/*.patch` | 主线 u-boot v2025.04 **没有** `lckfb-tspi-rk3566_defconfig`，官方通过 `board_lckfb-taishanpi` 专属补丁提供；因板名不同需在 userpatches 放副本。u-boot 的板级 DTS（`dts/upstream` 树）已自带，无需定制——u-boot 内嵌 DTS 只负责引导硬件（UART/MMC/USB），**屏幕由内核 DTS 驱动，u-boot 不涉及** |
| 装机定制 | `userpatches/customize-image.sh` + `overlay/` | 镜像生成阶段 chroot 内执行，overlay 以只读方式挂载到 `/tmp/overlay` |

---

## 二、使用方法（GitHub Actions）

仓库 **Actions** 页面 → **Build LCKFB-TSPI-686TP (RK3566 hibuffx)** → **Run workflow**。

**输入参数（全部可选，默认全量编译）：**

| 参数 | 说明 |
|---|---|
| `uboot_asset_url` | 上一步 Release 中 u-boot 产物的下载 URL（`u-boot-rockchip.bin` 或 `.deb`）。提供则**跳过 u-boot 编译** |
| `kernel_asset_url` | Release 中 `kernel-packages.tar.zst` 的 URL。提供则**跳过内核编译** |
| `base_image_url` | Release 中系统镜像 `.img.gz` 的 URL。提供则**跳过整包编译**，改用 基础镜像+新内核/新u-boot 重组镜像 |
| `release_tag` | 产物 Release tag（留空自动生成） |
| `skip_publish` | 只产出 Actions Artifact，不发布 Release（调试用） |

### 典型用法

1. **首次全量构建**（约 2.5–4 小时）：全部留空 → 并行产出 u-boot / 内核 debs / GNOME 镜像，发布 Release
2. **只改内核后快速出镜像**：粘贴 `base_image_url`（旧镜像）+ 留空 kernel → 重编内核 + 重组镜像（约 1–1.5 小时）
3. **只改 u-boot**：粘贴 `base_image_url` + `kernel_asset_url` → 只编 u-boot 重组（约 20–30 分钟）
4. **完全跳过编译**：三个 URL 全填 → 纯下载重组（约 15–20 分钟）

### 产物说明（每个 Release 包含）

```
u-boot-rockchip.bin / u-boot-rockchip-spi.bin   ← 引导加载器（dd 到镜像 bs=32k seek=1 位置）
linux-u-boot-lckfb-tspi-686tp-vendor_*.deb      ← u-boot 安装包
linux-image-*.deb / linux-dtb-*.deb / linux-headers-*.deb   ← 内核包（含 hibuffx DTB）
kernel-packages.tar.zst                         ← 内核包合集（kernel_asset_url 引用它）
Armbian_*.img.gz (+ .sha256)                    ← 完整系统镜像（烧录用，最常用）
Armbian_*.img.part.000/.001/...                 ← 裸镜像分卷（每卷 1950MB，cat 合并还原）
Armbian_*.img.sha                               ← 裸镜像 sha256（合并后校验用）
```

> **烧录**：最常用 `.img.gz`——`gunzip -dc X.img.gz | dd of=/dev/sdX bs=1M`。
> 需要裸镜像时：`cat X.img.part.* > X.img` 合并后用 `X.img.sha` 校验再 `dd`。
> GitHub Release 单文件上限 2GB，超过的产物（如 5GB 裸镜像）自动分卷；
> Actions Artifact 中的完整裸镜像保留 30 天。

---

## 三、编译细节

- **板型**：`lckfb-tspi-686tp`（新增 `.csc`，基于官方 `lckfb-taishanpi`，差异见文件头注释）
- **内核**：`BRANCH=vendor`（armbian/linux-rockchip `rk-6.1-rkr5.1`，与旧 6.1.141 同源）
- **u-boot**：主线 `u-boot/u-boot` `v2025.04` + rkbin 固件（BL31/DDR），binman 产出 `u-boot-rockchip.bin`
- **系统**：Debian trixie / GNOME 桌面（minimal 档）/ root 密码 `hibuffx888` / Asia-Shanghai / zh_CN.UTF-8
- **开机后**：tty 直接 root shell，gdm3 自动登录进 GNOME，蓝牙服务 `bt-attach` 自启

### 构建时长参考（GitHub Actions 4 核）

| 项 | 首次 | 缓存命中后 |
|---|---|---|
| u-boot | ~15–20 分钟 | 秒级（artifact 缓存） |
| 内核 vendor 6.1 | ~45–60 分钟 | 秒级（源码未变时） |
| 完整镜像（含 rootfs） | ~2.5–4 小时 | ~1–1.5 小时 |
| 重组镜像 | ~15–30 分钟 | — |

缓存（`cache/ccache` + `cache/artifacts`）由 `actions/cache` 按分支保存，镜像 Job 会在
源码/补丁未变化时**自动跳过内核与 u-boot 编译**。

---

## 四、日常维护

### 修改内核配置

```bash
# 交互式（本地 docker 环境）
./compile.sh kernel BOARD=lckfb-tspi-686tp BRANCH=vendor RELEASE=trixie \
  KERNEL_CONFIGURE=yes EXPERT=yes
# 确认后把产物 output/config/linux-rk35xx-vendor.config 覆盖回 userpatches/ 并提交
```

### 修改 DTS / 驱动

- 直接改 `userpatches/kernel/rk35xx-vendor-6.1/dt/` 下的 `.dts`（文件级覆盖，非补丁，最易维护）
- 驱动改动用 `git format-patch` 生成 `.patch` 放入 `userpatches/kernel/rk35xx-vendor-6.1/`
- 改完推送到本分支，Actions 重跑即可（配合 `base_image_url` 走重组模式最快）

### 同步上游 armbian/build

```bash
git fetch upstream https://github.com/armbian/build.git main
git rebase upstream/main          # 或 git merge
# userpatches 与 config/boards/*.csc 不在上游路径，天然无冲突
# 若官方 rk35xx vendor 内核升级（如 rkr6），按 hibuffx 迁移指南核对 DTS 节点
```

### 验证 DTS 可编译（可选，本地快速验证）

```bash
./compile.sh kernel-dtb BOARD=lckfb-tspi-686tp BRANCH=vendor RELEASE=trixie EXPERT=yes
```

---

## 五、注意事项

1. **`.csc` 社区板需要 `EXPERT=yes`**，workflow 已内置，勿移除
2. `userpatches/` 被上游 `.gitignore` 忽略，本分支用 `git add -f` 强制跟踪；
   同步上游时该目录不会被上游文件覆盖
3. 桌面自动登录通过 `DESKTOP_AUTOLOGIN=yes` + `customize-image.sh` 写 gdm3 配置实现
4. 镜像约 2.5–3GB（gz），Release 单 asset 上限 2GB，已拆分为多个 asset
   （如超限请用 `skip_publish` + Actions Artifact 下载）
5. 重组模式（repack）依赖 qemu-user-static 在 chroot 中重建 initrd，
   若 update-initramfs 失败会自动降级 mkimage 兜底；基础镜像来自本分支 Release，
   `armbianEnv.txt` 的 `fdtfile` 会被强制指向 hibuffx DTB

---

## 六、与旧 ophub 方案的对应关系

| 旧（ophub/amlogic-s9xxx-armbian + hibuffx） | 新（本分支） |
|---|---|
| 预编译内核 6.1.141.tar.gz | armbian/build 源码编译 vendor 6.1 |
| ophub/u-boot 预编译二进制 | 主线 u-boot v2025.04 源码编译 |
| rebuild 脚本组装镜像 | `image-full`（全量）或 `image-repack`（重组） |
| common-files 注入定制 | `customize-image.sh` + `overlay/` |
| dts 手动替换 | userpatches `dt/` 自动注入 |

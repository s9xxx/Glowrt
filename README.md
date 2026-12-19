# Glowrt

> 一个开箱即用的 OpenWrt 25.12 定制固件发行版 —— 中文界面、Argon 主题、Quickstart 首页、iStore 软件中心，全系列机型自动构建发布。

Glowrt 基于 OpenWrt 25.12，面向家用路由器与软路由，预置一套完整的中文 Web 使用体验：**Argon 主题 + 自定义登录背景**、**Quickstart 首页（内置 iStore 入口）**、**iStore 软件中心（≥128M 闪存机型）**，并统一使用 **IPK/opkg** 包格式。仓库内以 `devices/<target>` 管理各机型配方，GitHub Actions 每周四定时错峰构建并自动发布 Release。

## ✨ 特性与功能

| 类别 | 说明 |
| --- | --- |
| 🎨 **Argon 主题 + 登录背景** | 默认 LuCI 主题为 Argon，内置专属 Glowrt 登录背景图，登录页随机构图 |
| 🏠 **Quickstart 首页** | 首启直达 `quickstart` 首页（`quickstart` + `luci-app-quickstart` + `luci-lua-runtime`），语言固定 `zh-cn`，首页启动器内置 **iStore 软件中心** 快捷入口 |
| 🛒 **iStore 软件中心** | ≥128M 闪存机型通过 `DEVICE_PACKAGES` 注入 `luci-app-store` + `taskd` + `luci-lib-taskd` + `luci-lib-xterm` + `xz-utils`（含中文包），小闪存机型自动跳过 |
| 🌐 **Web 后台核心** | `luci`、`luci-base`、`luci-mod-admin-full`、`rpcd`、`uhttpd`、`uhttpd-mod-ubus`，并含 `luci-compat` 兼容层，旧版 luci-app 亦可在新版运行 |
| 🈶 **全中文界面** | 强制简体中文（uci-defaults 固定），argon-config、软件中心、首页全量中文化 |
| 📦 **IPK 包格式** | 全局关闭 APK（`CONFIG_USE_APK=n`），统一使用 opkg/ipk，避免 APK 兼容问题 |
| 📶 **MT798x WiFi 保障** | 联发科 Filogic/MT798x 机型强制校验 mt76 驱动 + wpad + 无线固件，杜绝「编译绿但没无线」 |
| 🏷️ **品牌统一** | 版本标识、Banner、固件文件名统一为 `Glowrt`，无 zerowrt/OpenWrt 残留字样 |
| ⚡ **ccache 加速** | 全量编译启用 ccache 缓存，argon / quickstart / iStore / nginx / taskd 等包跨构建复用，显著缩短编译时间 |
| 🤖 **自动构建发布** | 多机型 matrix 分组并行构建，每周四定时错峰触发，成功后自动上传固件到 Release |

## 🖼️ 界面预览

### 登录界面

![Glowrt 登录界面](docs/images/glowrt-login-ui.png)

### 后台菜单布局

![Glowrt 后台菜单布局](docs/images/glowrt-menu-ui.png)

## 📂 目录结构

- `devices/common/` —— 全机型共用的定制脚本（`zero-common.sh` 负责 argon/背景、LuCI、中文、quickstart、IPK、128M 注入、品牌与校验）
- `devices/<target>/` —— 单机型配方：`.config` + `diy.sh` + `patch` + DTS 覆盖
- `.github/workflows/glowrt-build.yml` —— 通用构建流程（workflow_call）
- `.github/workflows/glowrt-*.yml`、`kwrt-*.yml` —— 按机型分组的定时入口（每周四，依次延后 2 小时）

## 🚀 构建

在 GitHub 页面 **Actions** 中手动触发对应机型 workflow，或等待每周四定时任务。构建完成后：

1. 固件作为 Actions Artifact 上传；
2. 开启 Release 时自动打 `Glowrt-25.12-<机型>-<日期>` 标签并上传固件与 `sha256sums.txt`。

本地构建：

```bash
./scripts/feeds update -a && ./scripts/feeds install -a
cat devices/common/.config devices/<target>/.config > .config
bash devices/common/zero-common.sh prepare
make defconfig
bash devices/common/zero-common.sh force .config
bash devices/common/zero-common.sh verify .config
make -j$(nproc)
```

## 📥 下载

固件请到本项目 [Releases](../../releases) 页面获取，文件名格式 `Glowrt-25.12-<设备>-<日期>-<类型>.bin`，并以同目录 `sha256sums.txt` 校验。

## 📜 许可

本项目基于 OpenWrt（GPL-2.0）定制，源码遵循相应上游许可证。

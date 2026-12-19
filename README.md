# Glowrt

> 开箱即用的 OpenWrt 25.12 中文定制固件发行版：**Argon 主题 + 自定义登录背景**、**Quickstart 首页 + 网络向导**、**iStore 软件中心**、全中文 LuCI、IPK/opkg，覆盖官方平台与私有机型，由 GitHub Actions 自动构建并发布 Release。

本仓库既是 Glowrt 的源码仓库，也是构建配方仓库：基于 OpenWrt 25.12，通过 `devices/` 与 `selef/` 两层配置驱动固件定制，所有机型共用 `.github/workflows/glowrt-build.yml` 构建入口。默认管理后台为 **http://10.1.0.1**，用户名 **root**，密码 **root**。

## ✨ 核心特性

| 类别 | 说明 |
| --- | --- |
| 🎨 Argon + 登录背景 | 默认 LuCI 主题为 Argon，内置 Glowrt 专属登录背景图 |
| 🏠 Quickstart 首页 | 首次登录直达 Quickstart，内置网络向导与 iStore 入口 |
| 🈶 全中文界面 | 语言固定 `zh-cn`，argon-config、软件中心、首页全量中文化 |
| 🛒 iStore 软件中心 | ≥128M 闪存机型注入 `luci-app-store` + `taskd` + `luci-lib-taskd` + `luci-lib-xterm` + `xz-utils` |
| 📦 IPK / opkg | 全局关闭 APK（`CONFIG_USE_APK=n`），统一使用 ipk 包 |
| 📶 MT798x WiFi 保障 | 强制校验 mt76 驱动、wpad 与无线固件，杜绝「编译绿但没无线」 |
| 🧩 私有机型支持 | `selef/<slug>/` 管理 8 组厂商驱动、DTS、patch 与 `config.fragment` |
| ⚡ ccache 加速 | 8G ccache，按 `cache_key` 隔离缓存，多个机型并行构建不争抢缓存 |
| 🤖 自动 Release | 固件统一命名 `Glowrt-25.12-<device>-YYYYMMDD`，附带 `sha256sums.txt`，只创建不删除历史 |

## 🖼️ 界面预览

### 登录界面

![Glowrt 登录界面](docs/images/glowrt-login-ui.svg)

### Quickstart 首页

![Glowrt 后台首页](docs/images/glowrt-dashboard-ui.svg)

### 侧栏菜单与无线概况

![Glowrt 侧栏菜单](docs/images/glowrt-menu-ui.svg)

后台默认地址 **http://10.1.0.1**，用户名 **root**，密码 **root**。

---

## 🧭 构建与发布流程

![Glowrt 构建与发布流程](docs/images/glowrt-build-pipeline.svg)

四个 CMCC 机型（RAX3000M 算力版、XR30 算力版、XR30 NAND、RAX3000M NAND）已合并到 `glowrt-cmcc-trio.yml`，由一次触发拉起四个并行 job，各自使用独立 ccache 缓存键与 artifact 名称。

## 📂 仓库结构

| 路径 | 用途 |
| --- | --- |
| `devices/common/ui-profile.conf` | 品牌、主题、语言、首页、iStore、后台地址等单一事实来源 |
| `devices/common/zero-common.sh` | 统一注入 argon / 背景 / 中文 / quickstart / IPK / iStore，并执行 WiFi、后台地址与产物校验 |
| `devices/common/vendor-pack.sh`、`apply-pack.py` | 私有设备包注入与配置片段应用 |
| `devices/<target>/` | 官方平台机型配方：`.config`、`diy.sh`、patch、DTS 覆盖 |
| `devices/vendor_*/` | 从 kwrt / lede 移植的私有机型配方 |
| `selef/<slug>/` | 私有厂商资产：驱动、DTS、patch、`config.fragment` |
| `.github/workflows/glowrt-build.yml` | 通用 `workflow_call` 构建入口，含 ccache、校验、artifact、Release |
| `.github/workflows/glowrt-*.yml` | 按平台/机型拆分的定时与手动触发入口（含多机型并行矩阵） |
| `docs/images/` | 本页配图资源 |

## 📡 已适配平台与机型

- **MediaTek Filogic / MT798x**：MT7981、MT7986、MT7988/7987，含 CMCC RAX3000M / XR30 各容量版本、HY3000、TR3000-512、RAX3000Me、iKuai、BT-R320、MT798x Other 等
- **MediaTek**：MT7622、MT7623、MT7629、RAMIPS MT762x / MT76x8 / MT7620
- **Qualcomm**：IPQ50xx、IPQ53xx、IPQ60xx、IPQ807x、IPQ806x、IPQ40xx
- **其它平台**：Airoha AN7581、Rockchip RK35xx、Amlogic Meson / Meson8B、Allwinner sunxi、x86-64、ARMv8、MVEBU
- **私有机型**（`selef/`）：BE72 Pro、BT-R320、EW6000GX Pro、RG-X30E、S20、SL3000、RG-X30E Pro、RG-X60 新版

## 🚀 构建

### GitHub Actions

在 **Actions** 页面手动触发对应机型 workflow，或等待定时构建。流程为：

1. `glowrt-build.yml` 检出源码并应用 `devices/<target>` 配方与 patch；
2. `zero-common.sh` 注入统一 UI / 语言 / IPK / iStore 配置并硬校验；
3. 并行 job 各自使用 `cache_key` 对应的 ccache 缓存编译；
4. 产物按 `firmware-<target>-<device>` 隔离上传为 Artifact；
5. 开启 Release 时自动打标签 `Glowrt-25.12-<device>-YYYYMMDD` 并上传固件与校验文件。

复用构建入口的最小示例：

```yaml
jobs:
  build:
    uses: ./.github/workflows/glowrt-build.yml
    with:
      target: mediatek_filogic_cmcc_mt7981
      device: cmcc_rax3000m-emmc
      release_suffix: cmcc-rax3000m-emmc
      cache_key: cmcc-rax3000m-emmc
      make_release: true
      tag_prefix: Glowrt-25.12
    secrets: inherit
```

### 本地构建

```bash
git clone https://github.com/s9xxx/Glowrt.git
cd Glowrt && git checkout openwrt-25.12

./scripts/feeds update -a && ./scripts/feeds install -a
cat devices/common/.config devices/<target>/.config > .config
bash devices/common/zero-common.sh prepare
bash devices/common/zero-common.sh config .config
bash devices/common/zero-common.sh force .config
bash devices/common/zero-common.sh verify .config
make -j$(nproc)
```

## 📥 下载与校验

固件请到本仓库 [Releases](../../releases) 页面获取，文件名格式为 `Glowrt-25.12-<设备>-<日期>-<类型>.bin`（或对应的 `.img.gz` / `.itb`）。每个 Release 均附带 `sha256sums.txt`，下载后请先行校验。

## 📜 许可

本项目基于 OpenWrt（GPL-2.0）定制，源码遵循各上游组件相应许可证。

ifneq ($(CONFIG_USE_APK),)
  DEFAULT_PACKAGES += apk-mbedtls
else
  DEFAULT_PACKAGES += opkg
endif

# ---- Glowrt 全局默认包（Web 后台 + argon 主题 + quickstart 首页 + 简体中文）----
# 包格式固定为 IPK/opkg（Kconfig 层 USE_APK 默认 n）
GLOWRT_WEB := luci luci-base luci-compat luci-mod-admin-full rpcd \
	uhttpd uhttpd-mod-ubus
GLOWRT_THEME := luci-theme-argon luci-app-argon-config \
	luci-i18n-argon-config-zh-cn
GLOWRT_HOME := quickstart luci-app-quickstart luci-lua-runtime
GLOWRT_LANG := luci-i18n-base-zh-cn

# 仅当对应包 Makefile 存在时才加入，避免上游 tree 缺包导致 defconfig 报错。
# vendor 包由 devices/common/zero-common.sh 在 prepare 阶段落到 package/ 下。
define glowrt_default_pkg
  $(if $(wildcard $(TOPDIR)/package/$(1)/Makefile),$(1))
endef
DEFAULT_PACKAGES += $(foreach p,$(GLOWRT_WEB) $(GLOWRT_THEME) $(GLOWRT_HOME) $(GLOWRT_LANG),$(call glowrt_default_pkg,$(p)))
# 中文界面开关
CONFIG_LUCI_LANG_zh_Hans ?= y

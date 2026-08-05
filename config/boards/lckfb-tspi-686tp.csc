# Rockchip RK3566 quad core 1GB-2GB GBE eMMC USB3 WiFi
# hibuffx 定制板：LCKFB Taishan Pi + 6.86" MIPI 480x1280 触摸屏 + AP6256 WiFi/BT
# 基于官方 lckfb-taishanpi.csc，差异：
#   - BOOT_FDT_FILE 指向 hibuffx 定制 DTB（6.86 屏/触摸/WiFi/BLE 节点）
#   - DESKTOP_AUTOLOGIN=yes（root 自动登录 GNOME）
# 内核/驱动定制见 userpatches/kernel/rk35xx-vendor-6.1/ 与 userpatches/linux-rk35xx-vendor.config
BOARD_NAME="LCKFB Taishan Pi 686TP (hibuffx)"
BOARD_VENDOR="rockchip"
BOARDFAMILY="rk35xx"
BOARD_MAINTAINER="vincentTea"
INTRODUCED="2024"
BOOTCONFIG="lckfb-tspi-rk3566_defconfig"
BOOT_SOC="rk3566"
KERNEL_TARGET="vendor,current,edge"
KERNEL_TEST_TARGET="current,vendor"
BOOT_FDT_FILE="rockchip/rk3566-taishanpi-v10-hibuffx-686tp-ap6256.dtb"
BOOT_SCENARIO="spl-blobs"
IMAGE_PARTITION_TABLE="gpt"
DESKTOP_AUTOLOGIN="yes"
PLYMOUTH="yes"
BOOT_LOGO="desktop"

# Override family config for this board; let's avoid conditionals in family config.
function post_family_config__tspi_use_radxa_vendor() {
	display_alert "$BOARD" "Mainline U-Boot overrides for $BOARD - $BRANCH" "info"
	BOOTDELAY=1
	BOOTSOURCE="https://github.com/u-boot/u-boot"
	BOOTBRANCH="tag:v2025.04"
	BOOTPATCHDIR="v2025.04"
	BOOTDIR="u-boot-${BOARD}"
	UBOOT_TARGET_MAP="BL31=${RKBIN_DIR}/${BL31_BLOB} ROCKCHIP_TPL=${RKBIN_DIR}/${DDR_BLOB};;u-boot-rockchip.bin u-boot-rockchip-spi.bin"
	unset uboot_custom_postprocess write_uboot_platform write_uboot_platform_mtd # disable stuff from rockchip64_common; we're using binman here which does all the work already

	# Just use the binman-provided u-boot-rockchip.bin, which is ready-to-go
	function write_uboot_platform() {
		dd "if=$1/u-boot-rockchip.bin" "of=$2" bs=32k seek=1 conv=notrunc status=none
	}
}

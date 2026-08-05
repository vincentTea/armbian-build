#!/bin/bash

# arguments: $RELEASE $LINUXFAMILY $BOARD $BUILD_DESKTOP
#
# hibuffx 定制：LCKFB TaishanPi 686TP (RK3566)
# 在镜像内 chroot 执行（userpatches/overlay 以只读方式绑定挂载到 /tmp/overlay）
#
# 功能：
#   1. 安装 BLE 自启脚本与服务（bt-init.sh / bt-attach.service）
#   2. GNOME 桌面：gdm3 root 自动登录 + 跳过首次登录向导
#   3. 默认 root 密码由构建参数 ROOTPWD 控制（见 workflow）

RELEASE=$1
LINUXFAMILY=$2
BOARD=$3
BUILD_DESKTOP=$4

Main() {
	# ---------- 1. Bluetooth (AP6212/AP6256 BLE) ----------
	# bt-init.sh 显式控制 BT 芯片 GPIO 后执行 btattach（armbian 内核无 SDK rfkill-bt 驱动）
	install -m 0755 /tmp/overlay/usr/local/bin/bt-init.sh /usr/local/bin/bt-init.sh
	install -m 0644 /tmp/overlay/etc/systemd/system/bt-attach.service /etc/systemd/system/bt-attach.service
	# bt-init.sh 需要 gpioset（gpiod 工具）
	command -v gpioset >/dev/null 2>&1 || apt-get -y install -qq gpiod >/dev/null 2>&1 || true
	systemctl enable bt-attach.service

	# ---------- 2. GNOME desktop: root autologin + skip first-run wizard ----------
	if [[ "${BUILD_DESKTOP}" == "yes" ]] && command -v gdm3 >/dev/null 2>&1; then
		mkdir -p /etc/gdm3
		cat > /etc/gdm3/custom.conf <<- EOF
			[daemon]
			AutomaticLoginEnable = true
			AutomaticLogin = root
		EOF
		ln -sf /lib/systemd/system/gdm3.service /etc/systemd/system/display-manager.service
		rm -f /root/.not_logged_in_yet
	fi

	# ---------- 2b. Plymouth boot splash: ensure display modules in initramfs ----------
	if command -v plymouth >/dev/null 2>&1; then
		mkdir -p /etc/initramfs-tools
		for mod in rockchipdrm dw-mipi-dsi; do
			grep -qx "${mod}" /etc/initramfs-tools/modules 2>/dev/null || echo "${mod}" >> /etc/initramfs-tools/modules
		done
		update-initramfs -u 2>/dev/null || true
	fi

	# ---------- 3. Misc ----------
	# 时区/语言已由构建参数 TZDATA / DEST_LANG 写入，无需在此处理
}

Main "$@"

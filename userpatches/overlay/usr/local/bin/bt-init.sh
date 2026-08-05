#!/bin/bash
# TaishanPi AP6212/AP6256 (BCM43438/BCM43456) Bluetooth init via hci_uart
#
# 时序说明：
# - armbian 内核（linux-rockchip）已移除 SDK 的 rfkill-bt 驱动
#   （bluetooth-platdata 兼容节点无人绑定），不会自动管理 BT 芯片
#   电源/复位 GPIO，也不再打印 "bt turn on power" 日志。
#   因此本脚本改为显式控制 GPIO 后直接 btattach。
# - BT 复位 GPIO：gpio2 PB7（79，ACTIVE_HIGH 复位）→ 置 0 释放复位
# - BT 唤醒 GPIO：gpio2 PC1（81，ACTIVE_HIGH）→ 置 1
# - 若失败自动重试（芯片上电初始化需要时间）

BT_TTY=/dev/ttyS1
BT_SPEED=1500000

# 清理上次残留的 btattach 进程
pkill -f "btattach.*$BT_TTY" 2>/dev/null || true
sleep 1

modprobe hci_uart 2>/dev/null || true
modprobe btbcm 2>/dev/null || true

# 显式控制 BT 芯片 GPIO（替代已移除的 SDK rfkill-bt 驱动）
if command -v gpioset >/dev/null 2>&1; then
    gpioset gpiochip2 79=0 2>/dev/null || true   # 释放复位
    gpioset gpiochip2 81=1 2>/dev/null || true   # 唤醒
fi

# 芯片上电稳定
sleep 2

# btattach + 检测，失败重试
for i in $(seq 1 3); do
    btattach -B $BT_TTY -P bcm -S $BT_SPEED &
    sleep 3

    if hciconfig hci0 >/dev/null 2>&1; then
        rfkill unblock bluetooth
        hciconfig hci0 up
        exit 0
    fi
    pkill -f "btattach.*$BT_TTY" 2>/dev/null || true
    sleep 2
done

exit 1

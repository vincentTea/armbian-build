#!/bin/bash
# TaishanPi AP6212 (BCM43438) Bluetooth init via hci_uart
#
# 时序说明：
# 内核 rfkill-rk 驱动在启动后约 35s 才给 BT 芯片上电（"bt turn on power"），
# 如果 btattach 提前 attach，芯片未就绪会导致波特率切换超时（-110），
# hci0 进入坏状态，后续 hciconfig up 永远失败。
# 所以必须先等待上电信号，再进行 attach。

BT_TTY=/dev/ttyS1
BT_SPEED=1500000

# 清理上次残留的 btattach 进程
pkill -f "btattach.*$BT_TTY" 2>/dev/null || true
sleep 1

modprobe hci_uart 2>/dev/null || true
modprobe btbcm 2>/dev/null || true

# 等待内核 rfkill-rk 给 BT 芯片上电（最多等 50 秒）
for i in $(seq 1 50); do
    if dmesg | grep -q "bt turn on power" 2>/dev/null; then
        break
    fi
    sleep 1
done

# 芯片上电后等待稳定
sleep 2

# 此时芯片电源已稳定，执行 attach
btattach -B $BT_TTY -P bcm -S $BT_SPEED &
sleep 3

if hciconfig hci0 >/dev/null 2>&1; then
    rfkill unblock bluetooth
    hciconfig hci0 up
    exit 0
fi

exit 1

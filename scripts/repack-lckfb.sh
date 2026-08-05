#!/bin/bash
#==========================================================================
# repack-lckfb.sh - LCKFB TaishanPi 686TP (RK3566) 镜像重组脚本
#
# 用途：当 workflow 提供了 release 产物 URL 时，跳过对应类型的编译，
#       用「基础镜像 + 新内核 + 新 u-boot」重组出最终镜像：
#         1. 解压基础镜像
#         2. 写入 u-boot (u-boot-rockchip.bin @ bs=32k seek=1，与官方 write_uboot_platform 一致)
#         3. 挂载 boot/root 分区，替换内核（Image-<ver>、dtb、modules、firmware）
#         4. chroot + qemu-aarch64 重新生成 initrd/uInitrd
#         5. 确保 /boot/armbianEnv.txt 的 fdtfile 指向 hibuffx DTB
#         6. 重新压缩为 .img.gz 并生成 sha256
#
# 环境变量（由 workflow 传入）:
#   BASE_IMG       基础镜像 (.img.gz 或 .img)          必填
#   KERNEL_DEB_DIR 含 linux-image-*.deb/linux-dtb-*.deb 可选（缺省则沿用基础镜像内核）
#   UBOOT_BIN      u-boot-rockchip.bin                  可选（缺省则沿用基础镜像 u-boot）
#   OUT_DIR        输出目录                             默认 $PWD/repack-out
#   OUT_NAME       输出文件名 (.img.gz)                 默认自动生成
#
# 依赖（runner 上安装）：qemu-user-static, u-boot-tools(mkimage 兜底), lvm? 不需要
#==========================================================================
set -euo pipefail

require_root() { [[ "$(id -u)" -eq 0 ]] || { echo "需要 root 权限 (sudo)"; exit 1; }; }
require_root

: "${BASE_IMG:?BASE_IMG 未设置}"
OUT_DIR="${OUT_DIR:-${PWD}/repack-out}"
[[ -f "${BASE_IMG}" ]] || { echo "ERROR: BASE_IMG 不存在: ${BASE_IMG}"; exit 1; }
mkdir -p "${OUT_DIR}"

#----------------------------------------------------------------- 工作目录
WORK="$(mktemp -d /tmp/repack.XXXXXX)"
trap 'umount -l "${WORK}/root/boot" 2>/dev/null || true; umount -l "${WORK}/root/proc" 2>/dev/null || true; umount -l "${WORK}/root/sys" 2>/dev/null || true; umount -l "${WORK}/root/dev/pts" 2>/dev/null || true; umount -l "${WORK}/root/dev" 2>/dev/null || true; umount -l "${WORK}/root" 2>/dev/null || true; [[ -n "${LOOP_DEV:-}" ]] && losetup -d "${LOOP_DEV}" 2>/dev/null || true; rm -rf "${WORK}"' EXIT

echo "[1/6] 解压基础镜像"
IMG="${WORK}/base.img"
if [[ "${BASE_IMG}" == *.gz ]]; then
    gzip -dc "${BASE_IMG}" > "${IMG}"
else
    cp -f "${BASE_IMG}" "${IMG}"
fi
ls -lh "${IMG}"

#----------------------------------------------------------------- u-boot
if [[ -n "${UBOOT_BIN:-}" && -f "${UBOOT_BIN}" ]]; then
    echo "[2/6] 写入 u-boot: ${UBOOT_BIN}"
    dd "if=${UBOOT_BIN}" "of=${IMG}" bs=32k seek=1 conv=notrunc status=none
else
    echo "[2/6] 未提供 UBOOT_BIN，沿用基础镜像 u-boot"
fi

#----------------------------------------------------------------- 挂载
echo "[3/6] 挂载分区"
LOOP_DEV="$(losetup -f)"
losetup -P "${LOOP_DEV}" "${IMG}"
sleep 1
partprobe "${LOOP_DEV}" 2>/dev/null || true
sleep 1
lsblk "${LOOP_DEV}" -o NAME,PARTLABEL,FSTYPE

BOOT_PART="$(lsblk "${LOOP_DEV}" -no NAME,PARTLABEL | awk '$2=="armbi_boot"{print "/dev/"$1; exit}')"
ROOT_PART="$(lsblk "${LOOP_DEV}" -no NAME,PARTLABEL | awk '$2=="armbi_root"{print "/dev/"$1; exit}')"
[[ -z "${BOOT_PART}" ]] && BOOT_PART="${LOOP_DEV}p1"
[[ -z "${ROOT_PART}" ]] && ROOT_PART="${LOOP_DEV}p2"
[[ -b "${BOOT_PART}" && -b "${ROOT_PART}" ]] || { echo "ERROR: 找不到 boot/root 分区"; exit 1; }
echo "boot=${BOOT_PART} root=${ROOT_PART}"

mkdir -p "${WORK}/root"
mount -t ext4 "${ROOT_PART}" "${WORK}/root"
mkdir -p "${WORK}/root/boot"
mount -t ext4 "${BOOT_PART}" "${WORK}/root/boot"

#----------------------------------------------------------------- 内核替换
KERNEL_VERSION=""
if [[ -n "${KERNEL_DEB_DIR:-}" && -d "${KERNEL_DEB_DIR}" ]]; then
    echo "[4/6] 替换内核 (from ${KERNEL_DEB_DIR})"
    IMAGE_DEB="$(ls -t "${KERNEL_DEB_DIR}"/linux-image-*.deb 2>/dev/null | head -n1 || true)"
    DTB_DEB="$(ls -t "${KERNEL_DEB_DIR}"/linux-dtb-*.deb 2>/dev/null | head -n1 || true)"
    [[ -n "${IMAGE_DEB}" ]] || { echo "ERROR: 未找到 linux-image-*.deb"; exit 1; }

    if [[ -n "${DTB_DEB}" ]]; then
        dpkg-deb -x "${DTB_DEB}" "${WORK}/root/"
    fi
    dpkg-deb -x "${IMAGE_DEB}" "${WORK}/root/"

    # 新内核版本号（deb 解包后在 /boot/Image-<ver>）
    KERNEL_VERSION="$(basename "$(ls -d "${WORK}"/root/boot/Image-* 2>/dev/null | head -n1 | sed 's#^.*/boot/##')" 2>/dev/null | sed 's/^Image-//' || true)"
    [[ -n "${KERNEL_VERSION}" ]] || { echo "ERROR: 无法识别新内核版本"; exit 1; }
    echo "新内核版本: ${KERNEL_VERSION}"

    # 清理旧版本内核文件（boot 分区与 modules）
    for old in "${WORK}"/root/boot/Image-* "${WORK}"/root/boot/initrd.img-* \
               "${WORK}"/root/boot/uInitrd-* "${WORK}"/root/boot/System.map-* \
               "${WORK}"/root/boot/config-*; do
        [[ -e "${old}" ]] || continue
        base="$(basename "${old}")"
        case "${base}" in
            Image-${KERNEL_VERSION}|initrd.img-${KERNEL_VERSION}|uInitrd-${KERNEL_VERSION}) ;;
            *) rm -f "${old}" ;;
        esac
    done
    # Image 符号链接指向新内核
    ln -sf "Image-${KERNEL_VERSION}" "${WORK}/root/boot/Image"
    # 旧 modules 清理
    for mod in "${WORK}"/root/usr/lib/modules/*; do
        [[ -d "${mod}" && "$(basename "${mod}")" != "${KERNEL_VERSION}" ]] && rm -rf "${mod}"
    done
else
    echo "[4/6] 未提供 KERNEL_DEB_DIR，沿用基础镜像内核"
fi

#----------------------------------------------------------------- initrd 重建
if [[ -n "${KERNEL_VERSION}" ]]; then
    echo "[5/6] chroot 重建 initrd (qemu-aarch64)"
    if [[ ! -f /usr/bin/qemu-aarch64-static ]]; then
        apt-get -y install -qq qemu-user-static >/dev/null 2>&1 || true
    fi
    if [[ -f /usr/bin/qemu-aarch64-static ]]; then
        cp /usr/bin/qemu-aarch64-static "${WORK}/root/usr/bin/"
        mount --bind /proc "${WORK}/root/proc"
        mount --bind /sys "${WORK}/root/sys"
        mount --bind /dev "${WORK}/root/dev"
        mount --bind /dev/pts "${WORK}/root/dev/pts" 2>/dev/null || true

        chroot "${WORK}/root" /bin/bash -c "
            set -e
            depmod -a ${KERNEL_VERSION} >/dev/null 2>&1 || true
            update-initramfs -c -k ${KERNEL_VERSION}
        " || {
            echo "WARNING: update-initramfs 失败，尝试 mkimage 兜底"
            chroot "${WORK}/root" /bin/bash -c "
                if command -v mkimage >/dev/null 2>&1 && [[ -f /boot/initrd.img-${KERNEL_VERSION} ]]; then
                    mkimage -A arm64 -O linux -T ramdisk -C gzip -n uInitrd \
                        -d /boot/initrd.img-${KERNEL_VERSION} /boot/uInitrd-${KERNEL_VERSION}
                fi
            " || true
        }
        rm -f "${WORK}/root/usr/bin/qemu-aarch64-static"
    fi

    # uInitrd 链接（boot.scr 加载 ${prefix}uInitrd）
    if [[ -f "${WORK}/root/boot/uInitrd-${KERNEL_VERSION}" ]]; then
        ln -sf "uInitrd-${KERNEL_VERSION}" "${WORK}/root/boot/uInitrd"
    elif [[ -f "${WORK}/root/boot/initrd.img-${KERNEL_VERSION}" ]]; then
        ln -sf "initrd.img-${KERNEL_VERSION}" "${WORK}/root/boot/uInitrd" 2>/dev/null || true
    fi
    ls -lh "${WORK}/root/boot/" | grep -E "Image|initrd|uInitrd" || true
fi

#----------------------------------------------------------------- fdtfile
ENV_FILE="${WORK}/root/boot/armbianEnv.txt"
if [[ -f "${ENV_FILE}" ]]; then
    if grep -q "^fdtfile=" "${ENV_FILE}"; then
        sed -i 's|^fdtfile=.*|fdtfile=rockchip/rk3566-taishanpi-v10-hibuffx-686tp-ap6256.dtb|' "${ENV_FILE}"
    else
        echo "fdtfile=rockchip/rk3566-taishanpi-v10-hibuffx-686tp-ap6256.dtb" >> "${ENV_FILE}"
    fi
    echo "armbianEnv.txt fdtfile: $(grep '^fdtfile=' "${ENV_FILE}")"
fi

#----------------------------------------------------------------- 卸载 + 压缩
echo "[6/6] 卸载并压缩"
sync
umount -l "${WORK}/root/boot" 2>/dev/null || true
umount -l "${WORK}/root/proc" 2>/dev/null || true
umount -l "${WORK}/root/sys" 2>/dev/null || true
umount -l "${WORK}/root/dev/pts" 2>/dev/null || true
umount -l "${WORK}/root/dev" 2>/dev/null || true
umount -l "${WORK}/root" 2>/dev/null || true
losetup -d "${LOOP_DEV}" 2>/dev/null || true
LOOP_DEV=""

OUT_NAME="${OUT_NAME:-Armbian_$(date -u +%Y%m%d)_LCKFB-TSPI-686TP_repack.img.gz}"
echo "输出: ${OUT_DIR}/${OUT_NAME}"
if command -v pigz >/dev/null 2>&1; then
    pigz -9 -p 2 "${IMG}" && mv -f "${IMG}.gz" "${OUT_DIR}/${OUT_NAME}"
else
    gzip -f -9 "${IMG}" && mv -f "${IMG}.gz" "${OUT_DIR}/${OUT_NAME}"
fi
sha256sum "${OUT_DIR}/${OUT_NAME}" | tee "${OUT_DIR}/${OUT_NAME}.sha256"
echo "DONE: ${OUT_DIR}/${OUT_NAME}"

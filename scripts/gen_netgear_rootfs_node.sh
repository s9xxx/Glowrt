#!/bin/sh
#
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Author: Jascha Sundaresan <flizarthanon@gmail.com>
#
# This helper script generates a top-level 'rootfs' node for inclusion
# in a Flattened Image Tree (FIT) source (.its) file.  The node includes
# the size and SHA1 hash of a given root filesystem image and is used by
# certain Netgear devices which expect this metadata at the top level of
# the FIT structure.
#
# The resulting block is written to standard output and can be appended
# or inserted into an existing .its file by the OpenWrt build system.
# Example:
#     scripts/gen_netgear_rootfs_node.sh build_dir/.../root.squashfs > node.txt
#
# See also: scripts/mkits.sh, which generates the main FIT .its source.

ROOTFS_FILE="$1"
# 多机型构建时未选中的设备没有 per-device rootfs（root.squashfs+pkg= 为空），
# 回退到通用 rootfs，避免 image 生成阶段 FATAL ERROR 中断整轮编译。
if [ ! -f "${ROOTFS_FILE}" ]; then
  # PER_DEVICE_ROOTFS 模式下没有通用 root.squashfs，只有各机型的 root.squashfs+pkg=<id>；
  # 未选中的设备 ROOTFS_ID 为空，退而取任意一个已生成的 per-device rootfs。
  for cand in "$(dirname "${ROOTFS_FILE}")"/root.squashfs+pkg=*; do
    if [ -f "${cand}" ]; then
      echo "warning: ${ROOTFS_FILE} 不存在，使用 ${cand}" >&2
      ROOTFS_FILE="${cand}"
      break
    fi
  done
fi
if [ ! -f "${ROOTFS_FILE}" ]; then
  FALLBACK="$(dirname "${ROOTFS_FILE}")/root.squashfs"
  if [ -f "${FALLBACK}" ]; then
    echo "warning: ${ROOTFS_FILE} 不存在，使用 ${FALLBACK}" >&2
    ROOTFS_FILE="${FALLBACK}"
  fi
fi
# 若源码树里没有任何 rootfs（未选中的 profile 会走到这里），不输出节点；
# 否则 size/hash 为空会让 mkimage 解析 ITS 时报 syntax error，中断整轮编译。
if [ ! -f "${ROOTFS_FILE}" ]; then
  echo "warning: 未找到 ${ROOTFS_FILE}，跳过 Netgear 顶层 rootfs 节点（该 profile 未参与本轮构建）" >&2
  exit 0
fi
ROOTFS_SIZE=$(stat -c %s "${ROOTFS_FILE}")
ROOTFS_SHA1=$(
    sha1sum "${ROOTFS_FILE}" | awk '{ print "<0x" substr($0, 1, 8) \
                                          " 0x" substr($0, 9, 8) \
                                          " 0x" substr($0, 17, 8) \
                                          " 0x" substr($0, 25, 8) \
                                          " 0x" substr($0, 33, 8) ">" }'
)
cat <<EOF | sed 's/^/\t/'
rootfs {
	size = <${ROOTFS_SIZE}>;

	hash-1 {
		value = ${ROOTFS_SHA1};
		algo = "sha1";
	};
};

EOF

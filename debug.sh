#!/bin/sh
#Linux9800デバッグ用VMを起動する
cd "$(dirname "$0")"

MEM=${LINUX9800_MEM:-2048}
SMP=${LINUX9800_SMP:-2}

KVM=""
if [ -w /dev/kvm ]; then
	KVM="-enable-kvm -cpu host"
fi

# shellcheck disable=SC2086
exec qemu-system-x86_64 $KVM \
	-m "$MEM" -smp "$SMP" \
	-drive file=vm/disk.qcow2,format=qcow2,if=virtio \
	-netdev user,id=net0,hostfwd=tcp::2222-:22 -device virtio-net-pci,netdev=net0 \
	"$@"

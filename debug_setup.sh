#!/bin/sh
#Linux9800デバッグ用VMを作成し、Debianをpreseedで自動インストールする
#インストール時にLinux9800スタブも導入される
set -e
cd "$(dirname "$0")"

VM_DIR=vm
SERVE_DIR=$VM_DIR/serve
DISK=$VM_DIR/disk.qcow2
MEM=${LINUX9800_MEM:-2048}
SMP=${LINUX9800_SMP:-2}
PORT=18080
INSTALLER_BASE=https://deb.debian.org/debian/dists/trixie/main/installer-amd64/current/images/netboot/debian-installer/amd64

if [ -f "$DISK" ]; then
	echo "既にVMがあります: $DISK" >&2
	echo "作り直す場合は消してから実行してください" >&2
	exit 1
fi

mkdir -p "$SERVE_DIR"

#インストーラのカーネルとinitrdを取得する
for f in linux initrd.gz; do
	if [ ! -f "$VM_DIR/$f" ]; then
		echo "ダウンロード: $f"
		curl -o "$VM_DIR/$f" "$INSTALLER_BASE/$f"
	fi
done

#ディスクイメージを作成する
qemu-img create -f qcow2 "$DISK" 8G

#スタブをビルドして配布用ディレクトリへ置く
cc -O2 -Wall -o "$SERVE_DIR/linux9800" stub/linux9800.c
cp stub/linux9800.service "$SERVE_DIR/"

#preseedを用意する。プロキシ環境では環境変数のプロキシを実行時コピーへ注入する(リポジトリには残らない)
if [ -n "$http_proxy" ]; then
	PROXY_HOSTPORT=$(printf '%s' "$http_proxy" | sed -e 's|^[^/]*//||' -e 's|^[^@]*@||' -e 's|/.*$||')
	PROXY_HOST=${PROXY_HOSTPORT%%:*}
	PROXY_IP=$(getent ahostsv4 "$PROXY_HOST" | awk '{print $1}' | head -1)
	if [ -n "$PROXY_IP" ]; then
		LINUX9800_PROXY=$(printf '%s' "$http_proxy" | sed "s|$PROXY_HOST|$PROXY_IP|")
	else
		LINUX9800_PROXY=$http_proxy
	fi
	export LINUX9800_PROXY
fi
python3 - <<'PYEOF'
import os
proxy = os.environ.get("LINUX9800_PROXY", "")
src = open("preseed.cfg", encoding="utf-8").read()
lines = []
for line in src.splitlines():
	if line.startswith("d-i mirror/http/proxy"):
		line = "d-i mirror/http/proxy string " + proxy
	lines.append(line)
open("vm/serve/preseed.cfg", "w", encoding="utf-8").write("\n".join(lines) + "\n")
PYEOF

#スタブとpreseedの配布サーバーを立てる(ゲストからは10.0.2.2で見える)
(cd "$SERVE_DIR" && python3 -m http.server $PORT >/dev/null 2>&1) &
HTTP_PID=$!
trap 'kill $HTTP_PID 2>/dev/null || true' EXIT

KVM=""
if [ -w /dev/kvm ]; then
	KVM="-enable-kvm -cpu host"
fi

#インストーラを起動する。インストール完了後の再起動でQEMUが終了する(-no-reboot)
echo "Debianの自動インストールを開始します"
# shellcheck disable=SC2086
qemu-system-x86_64 $KVM \
	-m "$MEM" -smp "$SMP" \
	-drive file="$DISK",format=qcow2,if=virtio \
	-netdev user,id=net0 -device virtio-net-pci,netdev=net0 \
	-kernel "$VM_DIR/linux" -initrd "$VM_DIR/initrd.gz" \
	-append "auto=true priority=critical preseed/url=http://10.0.2.2:$PORT/preseed.cfg debian-installer/locale=en_US.UTF-8 keyboard-configuration/xkb-keymap=jp hostname=linux9800 console=ttyS0,115200" \
	-nographic -no-reboot

echo "インストールが完了しました。./debug.sh で起動できます"

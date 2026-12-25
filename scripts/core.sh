#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [ ! -f build-profile.json5 ]; then
  cp build-profile.example.json5 build-profile.json5
fi
export DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
native="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}/default/openharmony/native"
export PATH="$PWD/.local/go/bin:$native/llvm/bin:$PATH"
export GOPATH="$PWD/.local/gopath" GOCACHE="$PWD/.local/gocache"
export CC=aarch64-unknown-linux-ohos-clang CXX=aarch64-unknown-linux-ohos-clang++
export GOOS=linux GOARCH=arm64 CGO_ENABLED=1
mkdir -p entry/libs/arm64-v8a .local
runtime="$(go env GOROOT)/src/runtime"
# OHOS dlopen does not supply argc/argv. Reuse Go's shared-library bootstrap for this ABI.
sed 's/_rt0_arm64_android/_rt0_arm64_linux/g' "$runtime/rt0_android_arm64.s" > .local/rt0_linux_arm64.s
# HarmonyOS grants packet I/O on VPN descriptors but restricts fstat. Query socket type instead.
gvisor="$(cd core && go mod download -json github.com/metacubex/gvisor | awk -F '"' '/"Dir":/ {print $4}')"
test -f "$gvisor/go.mod"
local_gvisor="$PWD/.local/$(basename "$gvisor")"
if [ ! -d "$local_gvisor" ]; then
  cp -R "$gvisor" "$local_gvisor"
  chmod -R u+w "$local_gvisor"
fi
endpoint=pkg/tcpip/link/fdbased/endpoint.go
sed '/^func IsSocketFD(fd int)/,/^}/c\
func IsSocketFD(fd int) (bool, error) {\
    _, err := unix.GetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_TYPE)\
    if err == unix.ENOTSOCK { return false, nil }\
    return err == nil, err\
}
' "$gvisor/$endpoint" > "$local_gvisor/$endpoint"
grep -q 'unix.GetsockoptInt(fd, unix.SOL_SOCKET, unix.SO_TYPE)' "$local_gvisor/$endpoint"
cp core/go.mod .local/ohos.mod
cp core/go.sum .local/ohos.sum
cat > .local/ohos.json <<EOF
{"Replace":{
  "$runtime/tls_arm64.s":"$PWD/scripts/ohos/tls_arm64.s",
  "$runtime/rt0_linux_arm64.s":"$PWD/.local/rt0_linux_arm64.s"
}}
EOF
cd core
go mod edit -modfile=../.local/ohos.mod -replace="github.com/metacubex/gvisor=$local_gvisor"
go build -modfile=../.local/ohos.mod -overlay=../.local/ohos.json -buildmode=c-shared -tags with_gvisor -trimpath \
  -ldflags '-s -w -X github.com/metacubex/mihomo/constant.Version=v1.19.35 -extldflags=-Wl,-soname,libverge.so' \
  -o ../entry/libs/arm64-v8a/libverge.so .

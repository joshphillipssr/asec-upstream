#!/usr/bin/env bash
# ASEC 单二进制构建脚本：静态导出前端并嵌入 Go 二进制。
#
# 可选环境变量：
#   ASEC_TARGET_OS=linux             目标系统，默认当前系统
#   ASEC_TARGET_ARCH=amd64           目标架构，默认当前架构
#   ASEC_BUILD_VERSION=v0.3.0        构建版本，默认取 git describe
#   ASEC_OUTPUT=/path/to/asec       输出路径
#   ASEC_SKIP_NPM_CI=1               跳过 npm ci，复用现有依赖
#   ASEC_GOSUMDB=sum.golang.org      Go checksum database
set -euo pipefail

cd "$(cd "$(dirname "$0")" && pwd)"

info() { printf '\033[36m[*]\033[0m %s\n' "$*"; }
ok() { printf '\033[32m[+]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

command -v go >/dev/null 2>&1 || die "未检测到 Go（项目需要 Go 1.26 或更高版本）"
command -v npm >/dev/null 2>&1 || die "未检测到 npm（前端静态构建需要 Node.js/npm）"
command -v rsync >/dev/null 2>&1 || die "未检测到 rsync"

ASEC_GOSUMDB="${ASEC_GOSUMDB:-sum.golang.org}"
ASEC_TARGET_OS="${ASEC_TARGET_OS:-$(GOSUMDB="$ASEC_GOSUMDB" go env GOOS)}"
ASEC_TARGET_ARCH="${ASEC_TARGET_ARCH:-$(GOSUMDB="$ASEC_GOSUMDB" go env GOARCH)}"

if [ -z "${ASEC_BUILD_VERSION:-}" ]; then
  if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    ASEC_BUILD_VERSION="$(git describe --tags --always --dirty)"
  else
    ASEC_BUILD_VERSION="dev"
  fi
fi

ASEC_BINARY_NAME="asec"
[ "$ASEC_TARGET_OS" = "windows" ] && ASEC_BINARY_NAME="asec.exe"
ASEC_OUTPUT="${ASEC_OUTPUT:-dist/asec-${ASEC_TARGET_OS}-${ASEC_TARGET_ARCH}/${ASEC_BINARY_NAME}}"

info "构建前端静态资源"
if [ "${ASEC_SKIP_NPM_CI:-0}" != "1" ]; then
  (cd web && npm ci)
fi
(cd web && npm run build:static)

info "同步前端资源到 server/webui/dist"
mkdir -p server/webui/dist
rsync -a --delete web/out/ server/webui/dist/

info "编译 ${ASEC_TARGET_OS}/${ASEC_TARGET_ARCH}，版本 ${ASEC_BUILD_VERSION}"
mkdir -p "$(dirname "$ASEC_OUTPUT")"
GOSUMDB="$ASEC_GOSUMDB" \
CGO_ENABLED=0 \
GOOS="$ASEC_TARGET_OS" \
GOARCH="$ASEC_TARGET_ARCH" \
go build \
  -tags embedui \
  -trimpath \
  -ldflags "-s -w -X main.version=${ASEC_BUILD_VERSION}" \
  -o "$ASEC_OUTPUT" \
  ./cmd/asec

ok "编译完成：$ASEC_OUTPUT"
if command -v file >/dev/null 2>&1; then
  file "$ASEC_OUTPUT"
fi

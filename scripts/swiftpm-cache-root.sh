#!/bin/zsh
# SwiftPM 依赖缓存根目录（cache-path）。
#
# 克隆下来的包仓库（例如 Sparkle）和 binary artifact 压缩包都落在 cache-path 下。
# 这里默认使用用户级持久目录，并且不按 VERSION/BUILD 分目录：版本号一变就换目录，
# 会让缓存永远命中不了，每次构建都重新克隆仓库并重新下载十几 MB 的构件。
# scratch 路径仍按版本、Build 和资源配置隔离，本文件只影响依赖缓存。
#
# 缓存目录里的内容不会被编译进 App：会写进二进制的构建路径来自 scratch，
# 所以这里放在 $HOME 下也不会重新引入用户目录泄漏。
if [[ -z "${SAYALL_SWIFTPM_CACHE_ROOT:-}" ]]; then
  SAYALL_SWIFTPM_CACHE_ROOT="$HOME/Library/Caches/SayAll/swiftpm"
fi
export SAYALL_SWIFTPM_CACHE_ROOT
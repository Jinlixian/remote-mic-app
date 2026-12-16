#!/bin/zsh
# SwiftPM 依赖缓存根目录（cache-path）。
#
# 克隆下来的包仓库（例如 Sparkle）和 binary artifact 压缩包都落在 cache-path 下。
# 默认放在仓库内的 .swiftpm-cache/：系统会定期清理 ~/Library/Caches，/private/tmp 也会被清，
# 只有仓库目录能长期留住这 60 MB 依赖，避免每次版本升级或系统清理后重新克隆并下载构件。
# 缓存不按版本或 Build 分目录：按版本分目录等于每次升级都换空目录，永远命中不了。
# 命中就完全离线复用；缺失时 SwiftPM 自行下载并写回这个目录。目录已加入 .gitignore，
# 不进入版本控制。链接 worktree 复用主 worktree 的同一份缓存，避免每个任务各存一份、各下一次。
# 缓存只参与依赖解析，不会写进 App；会写进二进制的构建路径来自 scratch，
# 因此缓存放在仓库内不会重新引入用户目录泄漏。
if [[ -z "${SAYALL_SWIFTPM_CACHE_ROOT:-}" ]]; then
  cache_repo_root="${ROOT:-${0:A:h:h}}"
  cache_common_dir="$(git -C "$cache_repo_root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  if [[ -n "$cache_common_dir" && -d "$cache_common_dir" ]]; then
    cache_repo_root="${cache_common_dir:h}"
  fi
  SAYALL_SWIFTPM_CACHE_ROOT="$cache_repo_root/.swiftpm-cache"
fi
export SAYALL_SWIFTPM_CACHE_ROOT
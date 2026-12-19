#!/usr/bin/env bash
# 交叉验证原生签名器：把 android 侧的 SuiKeySigner.java 用普通 JVM 编译并
# 对着 sui_dart 生成的参考向量跑一遍。
#
# 为什么要有这个脚本：签名代码一旦算错，钱包是「能装、能跑、签出来的东西
# 链上不认」——这种错误在模拟器上手点一遍未必发现。这里用固定向量把它钉死。
#
# 用法：bash tool/verify_signer.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BC="$(find "${HOME}/.gradle/caches/modules-2/files-2.1/org.bouncycastle/bcprov-jdk18on" -name "bcprov-jdk18on-*.jar" | sort | tail -1)"

if [ -z "${BC}" ]; then
  echo "找不到 bcprov jar；先跑一次 flutter build apk 让 gradle 下载依赖。" >&2
  exit 1
fi

OUT="$(mktemp -d)"
trap 'rm -rf "${OUT}"' EXIT

javac -nowarn -cp "${BC}" -d "${OUT}" \
  "${ROOT}/android/app/src/main/java/com/mizu/mizu_wallet/SuiKeySigner.java" \
  "${ROOT}/tool/signer_vectors/Verify.java"

java -cp "${OUT}:${BC}" com.mizu.mizu_wallet.Verify

#!/usr/bin/env bash
# 增强词表候选回归：用真实 librime 查询 yeecean_daily / yeecean_tech 词表，
# 验证每个表至少 3 个长词全拼候选与 1 个常用词候选都落在首屏，并输出排名。
#
# 由 tests/integration.sh 在容器内、普通用户首轮部署之后，以该用户身份调用。
# lexicons/{daily,tech}.tsv 已是构建强依赖，缺失时直接失败。
#
# 环境变量：
#   RIME_USER_DIR     已部署 rime 用户目录（默认 $HOME/.config/ibus/rime）
#   RIME_SHARED_DIR   系统共享数据目录（默认 /usr/share/rime-data）
#   RIME_SCHEMA       schema（默认 rime_ice）
#   RIME_LEXICON_DIR  词表目录（默认 <repo>/lexicons）
#   CC                C 编译器（默认 cc）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

USER_DIR="${RIME_USER_DIR:-${HOME:-}/.config/ibus/rime}"
SHARED_DIR="${RIME_SHARED_DIR:-/usr/share/rime-data}"
SCHEMA="${RIME_SCHEMA:-rime_ice}"
LEXICON_DIR="${RIME_LEXICON_DIR:-$ROOT_DIR/lexicons}"
CC="${CC:-cc}"

log() { printf '\n==> %s\n' "$*"; }
fail() { printf 'candidates: %s\n' "$*" >&2; exit 1; }

[[ -d "$USER_DIR" ]] || fail "missing rime user directory: $USER_DIR"
[[ -d "$USER_DIR/build" ]] || fail "missing rime build directory: $USER_DIR/build (deploy first)"

SOURCE="$ROOT_DIR/tests/candidates.c"
[[ -f "$SOURCE" ]] || fail "missing helper source: $SOURCE"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 所有查询共用临时用户目录，避免个人学习记录影响排名或被测试写入。
probe="$TMP_DIR/probe"
mkdir "$probe"
ln -s "$(realpath "$USER_DIR/build")" "$probe/build"
ln -s "$(realpath "$USER_DIR/lua")" "$probe/lua"

log "Compiling librime candidate helper"
if ! "$CC" -O2 -o "$TMP_DIR/candidates" "$SOURCE" -lrime; then
  fail "failed to compile candidate helper (need gcc and librime-dev)"
fi
[[ -x "$TMP_DIR/candidates" ]] || fail "compiled helper is not executable"

log "Selecting test words from $LEXICON_DIR"
cases_file="$TMP_DIR/cases.txt"
if ! python3 - "$LEXICON_DIR" >"$cases_file" <<'PY'
import os
import re
import sys

lexicon_dir = sys.argv[1]
CJK = re.compile(r"[\u3400-\u4DBF\u4E00-\u9FFF]")
PINYIN = re.compile(r"^[a-z]+(?: [a-z]+)*$")


def load(table):
    path = os.path.join(lexicon_dir, f"{table}.tsv")
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        sys.stderr.write(f"{table}: lexicon missing or empty: {path}\n")
        sys.exit(2)
    entries = []
    with open(path, encoding="utf-8") as handle:
        for lineno, line in enumerate(handle, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) != 3:
                sys.stderr.write(
                    f"{table}:{lineno}: expected 3 tab-separated fields, "
                    f"got {len(parts)}\n")
                sys.exit(2)
            word, pinyin, weight = (part.strip() for part in parts)
            if not CJK.search(word):
                sys.stderr.write(
                    f"{table}:{lineno}: word has no CJK character: {word}\n")
                sys.exit(2)
            if not PINYIN.match(pinyin):
                sys.stderr.write(
                    f"{table}:{lineno}: invalid pinyin "
                    f"(expect lowercase a-z, space-separated): {pinyin}\n")
                sys.exit(2)
            try:
                weight_int = int(weight)
            except ValueError:
                sys.stderr.write(f"{table}:{lineno}: invalid weight: {weight}\n")
                sys.exit(2)
            if not 20 <= weight_int <= 100:
                sys.stderr.write(
                    f"{table}:{lineno}: weight out of range 20..100: "
                    f"{weight_int}\n")
                sys.exit(2)
            entries.append((len(CJK.findall(word)), weight_int, word, pinyin))
    return entries


for table in ("daily", "tech"):
    entries = load(table)
    long_entries = sorted((e for e in entries if e[0] >= 4), key=lambda e: -e[1])
    common_entries = sorted((e for e in entries if e[0] <= 3), key=lambda e: -e[1])
    if len(long_entries) < 3:
        sys.stderr.write(
            f"{table}: need >=3 long words (>=4 han chars), "
            f"found {len(long_entries)}\n")
        sys.exit(2)
    if not common_entries:
        sys.stderr.write(
            f"{table}: need >=1 common word (<=3 han chars), found 0\n")
        sys.exit(2)
    for _han, _weight, word, pinyin in long_entries[:3]:
        sys.stdout.write(f"{table}\tlong\t{word}\t{pinyin}\n")
    for _han, _weight, word, pinyin in common_entries[:1]:
        sys.stdout.write(f"{table}\tcommon\t{word}\t{pinyin}\n")
PY
then
  fail "lexicon parsing or selection failed (see errors above)"
fi

mapfile -t cases < "$cases_file"

if (( ${#cases[@]} == 0 )); then
  fail "no test cases produced from lexicons/{daily,tech}.tsv"
fi

log "Querying candidates via librime (schema: $SCHEMA)"
total=0
passed=0
for case_line in "${cases[@]}"; do
  IFS=$'\t' read -r table kind word pinyin <<< "$case_line"
  pinyin_nospace="$(printf '%s' "$pinyin" | tr -d ' ')"
  if ! output="$("$TMP_DIR/candidates" "$probe" "$SHARED_DIR" "$SCHEMA" "$word" "$pinyin_nospace" 2>&1)"; then
    printf '  FAIL  %s/%s  %s  (helper exited non-zero)\n' "$table" "$kind" "$word"
    printf '%s\n' "$output" | sed 's/^/    /' >&2
    exit 1
  fi
  page_size="$(printf '%s\n' "$output" | sed -n 's/^page_size=//p' | head -n1)"
  rank="$(printf '%s\n' "$output" | sed -n 's/^rank=//p' | head -n1)"
  total=$((total + 1))
  if [[ -z "$rank" ]]; then
    printf '  FAIL  %s/%s  %s  (no rank reported)\n' "$table" "$kind" "$word"
    printf '%s\n' "$output" | sed 's/^/    /' >&2
    exit 1
  fi
  if (( rank == 0 )); then
    printf '  FAIL  %s/%s  %s  (candidate not found)\n' "$table" "$kind" "$word"
    printf '%s\n' "$output" | sed 's/^/    /' >&2
    exit 1
  fi
  if [[ -z "$page_size" ]] || (( rank > page_size )); then
    printf '  FAIL  %s/%s  %s  rank=%s not on first screen (page_size=%s)\n' \
      "$table" "$kind" "$word" "$rank" "${page_size:-?}"
    printf '%s\n' "$output" | sed 's/^/    /' >&2
    exit 1
  fi
  printf '  PASS  %s/%s  %s  pinyin=%s  rank=%s\n' \
    "$table" "$kind" "$word" "$pinyin" "$rank"
  passed=$((passed + 1))
done

printf '\ncandidate regression: %d/%d passed\n' "$passed" "$total"

probe_rank() {
  "$TMP_DIR/candidates" "$probe" "$SHARED_DIR" "$SCHEMA" "$@" | sed -n 's/^rank=//p'
}

[[ "$(probe_rank 甲辰龙年正月初一 N20240210)" == 1 ]] || fail "lunar conversion failed"
echo "PASS  lunar calendar"
before="$(probe_rank 视界 shijie)"
[[ "$before" =~ ^[1-9][0-9]*$ ]] && (( before > 1 )) || fail "expected non-leading candidate, got $before"
for attempt in 1 2 3; do
  probe_rank 视界 shijie --learn >/dev/null
done
# 每次调用均重新创建进程和会话，排除仅在内存中改变排序的情况。
after="$(probe_rank 视界 shijie)"
[[ "$after" == 1 ]] || fail "learning did not promote 视界 ($before -> $after)"
echo "PASS  persistent learning: 视界 $before -> $after"

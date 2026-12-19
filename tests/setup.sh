#!/usr/bin/env bash
# rime-ice-setup 的隔离测试：不触碰真实用户目录和系统目录。
#
# 用法：bash tests/setup.sh
# 通过环境变量把脚本指向临时目录，并用 PATH 中的假 rime_deployer 记录调用参数。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP="$SCRIPT_DIR/../packaging/rime-ice-setup"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export RIME_ICE_USER_DIR="$TMP/user"
export RIME_ICE_SHARED_DIR="$TMP/shared"
export RIME_ICE_TEMPLATE_DIR="$TMP/templates"
STUB_LOG="$TMP/deployer.log"
export STUB_LOG

# 假的 rime_deployer：记录参数，并可通过 DEPLOYER_FAIL=1 模拟失败。
mkdir -p "$TMP/bin" "$RIME_ICE_SHARED_DIR" "$RIME_ICE_TEMPLATE_DIR" "$TMP/other"
cat > "$TMP/bin/rime_deployer" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$STUB_LOG"
[ "${DEPLOYER_FAIL:-0}" -eq 0 ] || exit 1
echo "  - schema: rime_ice" > "$4/default.yaml"
printf 'translator:\n  enable_user_dict: %s\n' "${LEARNING:-true}" > "$4/rime_ice.schema.yaml"
for dict in rime_ice melt_eng radical_pinyin; do
    echo table > "$4/$dict.table.bin"
    echo prism > "$4/$dict.prism.bin"
done
if [ "${EMPTY_TABLE:-0}" = 1 ]; then : > "$4/rime_ice.table.bin"; fi
EOF
chmod +x "$TMP/bin/rime_deployer"
export PATH="$TMP/bin:$PATH"

export DBUS_SESSION_BUS_ADDRESS=test
printf '%s\n' '#!/bin/sh' 'echo "${ENGINE:-rime}"' > "$TMP/bin/ibus"
chmod +x "$TMP/bin/ibus"
mkdir "$RIME_ICE_SHARED_DIR/lua"
echo lunar > "$RIME_ICE_SHARED_DIR/lua/lunar.db"

# 最小化的共享数据和模板。
echo "schema" > "$RIME_ICE_SHARED_DIR/rime_ice.schema.yaml"
echo "dict" > "$RIME_ICE_SHARED_DIR/rime_ice.dict.yaml"
echo "upstream v1" > "$RIME_ICE_TEMPLATE_DIR/default.yaml"
cp "$SCRIPT_DIR/../packaging/default.custom.yaml" "$RIME_ICE_TEMPLATE_DIR/default.custom.yaml"

PASS=0
ok() {
    PASS=$((PASS + 1))
    echo "ok $PASS - $1"
}

fail() {
    echo "not ok - $1" >&2
    exit 1
}

assert_exists() { [ -e "$1" ] || fail "应存在：$1"; }
assert_absent() { [ ! -e "$1" ] && [ ! -L "$1" ] || fail "不应存在：$1"; }
assert_same() { cmp -s "$1" "$2" || fail "内容应相同：$1 vs $2"; }

assert_deployer_called() {
    [ "$(cat "$STUB_LOG")" = "--build
$RIME_ICE_USER_DIR
$RIME_ICE_SHARED_DIR
$RIME_ICE_USER_DIR/build" ] || fail "rime_deployer 参数不符合预期：$(cat "$STUB_LOG")"
}

USER_DIR="$RIME_ICE_USER_DIR"
HASH_FILE="$USER_DIR/.my-ibus-rime-ice-default.sha256"
hash_of() { sha256sum "$1" | awk '{print $1}'; }

# ---- 1. 首次运行：创建全部文件并调用部署 ----
"$SETUP" >/dev/null
assert_exists "$USER_DIR/default.yaml"
assert_exists "$HASH_FILE"
assert_exists "$USER_DIR/default.custom.yaml"
assert_exists "$USER_DIR/my_words.dict.yaml"
assert_exists "$USER_DIR/build"
assert_same "$USER_DIR/default.yaml" "$RIME_ICE_TEMPLATE_DIR/default.yaml"
assert_same "$USER_DIR/default.custom.yaml" "$SCRIPT_DIR/../packaging/default.custom.yaml"
[ "$(cat "$HASH_FILE")" = "$(hash_of "$RIME_ICE_TEMPLATE_DIR/default.yaml")" ] || fail "哈希记录错误"
grep -q '^name: my_words$' "$USER_DIR/my_words.dict.yaml" || fail "个人词典头部错误"
[ "$(stat -c '%a' "$USER_DIR/default.yaml")" = "644" ] || fail "default.yaml 权限应为 0644"
[ "$(stat -c '%a' "$USER_DIR/my_words.dict.yaml")" = "644" ] || fail "个人词典权限应为 0644"
assert_deployer_called
ok "首次运行创建配置、个人词典并部署"

# ---- 2. 重复运行：不覆盖用户修改的 default.custom.yaml 和个人词典 ----
echo "# my tweak" >> "$USER_DIR/default.custom.yaml"
printf '高性能计算\tgao xing neng ji suan\t100\n' >> "$USER_DIR/my_words.dict.yaml"
cp "$USER_DIR/default.custom.yaml" "$TMP/custom.before"
cp "$USER_DIR/my_words.dict.yaml" "$TMP/words.before"
"$SETUP" >/dev/null
assert_same "$USER_DIR/default.custom.yaml" "$TMP/custom.before"
assert_same "$USER_DIR/my_words.dict.yaml" "$TMP/words.before"
ok "重复运行保留 default.custom.yaml 和个人词典"

# ---- 3. 包升级：未修改的 default.yaml 自动更新 ----
echo "upstream v2" > "$RIME_ICE_TEMPLATE_DIR/default.yaml"
"$SETUP" >/dev/null
assert_same "$USER_DIR/default.yaml" "$RIME_ICE_TEMPLATE_DIR/default.yaml"
[ "$(cat "$HASH_FILE")" = "$(hash_of "$RIME_ICE_TEMPLATE_DIR/default.yaml")" ] || fail "升级后哈希未更新"
assert_absent "$USER_DIR/default.ice-upstream.yaml.new"
ok "未修改的 default.yaml 随包升级"

# ---- 4. 包升级：用户修改过的 default.yaml 被保留，新模板另存为 .new ----
echo "# user edit" >> "$USER_DIR/default.yaml"
echo "upstream v3" > "$RIME_ICE_TEMPLATE_DIR/default.yaml"
cp "$USER_DIR/default.yaml" "$TMP/default.before"
"$SETUP" >/dev/null 2>"$TMP/stderr"
assert_same "$USER_DIR/default.yaml" "$TMP/default.before"
assert_same "$USER_DIR/default.ice-upstream.yaml.new" "$RIME_ICE_TEMPLATE_DIR/default.yaml"
grep -q "修改过 default.yaml" "$TMP/stderr" || fail "应提示用户文件已修改"
ok "修改过的 default.yaml 保留并另存新版模板"

# ---- 5. 不归本工具管理的 default.yaml（无哈希文件）：保留 ----
rm -rf "$USER_DIR"
mkdir -p "$USER_DIR"
echo "pre-existing" > "$USER_DIR/default.yaml"
"$SETUP" >/dev/null 2>"$TMP/stderr"
[ "$(cat "$USER_DIR/default.yaml")" = "pre-existing" ] || fail "覆盖了用户原有的 default.yaml"
assert_same "$USER_DIR/default.ice-upstream.yaml.new" "$RIME_ICE_TEMPLATE_DIR/default.yaml"
grep -q "非本工具管理" "$TMP/stderr" || fail "应提示文件不归本工具管理"
ok "非本工具管理的 default.yaml 被保留"

# ---- 6. 符号链接保护：拒绝写入，链接目标不受影响 ----
echo "victim" > "$TMP/other/victim.yaml"
rm -f "$USER_DIR/default.custom.yaml"
ln -s "$TMP/other/victim.yaml" "$USER_DIR/default.custom.yaml"
if "$SETUP" >/dev/null 2>"$TMP/stderr"; then
    fail "应拒绝通过符号链接写入"
fi
grep -q "符号链接" "$TMP/stderr" || fail "应说明拒绝原因"
[ "$(cat "$TMP/other/victim.yaml")" = "victim" ] || fail "链接目标被修改"
ok "受管文件是符号链接时拒绝运行"

rm "$USER_DIR/default.custom.yaml"
rm -f "$USER_DIR/default.yaml"
ln -s "$TMP/other/victim.yaml" "$USER_DIR/default.yaml"
if "$SETUP" >/dev/null 2>&1; then
    fail "default.yaml 为符号链接时应拒绝运行"
fi
[ "$(cat "$TMP/other/victim.yaml")" = "victim" ] || fail "链接目标被修改"
ok "default.yaml 是符号链接时拒绝运行"

# ---- 7. 用户目录本身是符号链接：拒绝 ----
rm -rf "$USER_DIR"
ln -s "$TMP/other" "$USER_DIR"
if "$SETUP" >/dev/null 2>&1; then
    fail "用户目录为符号链接时应拒绝运行"
fi
[ "$(cat "$TMP/other/victim.yaml")" = "victim" ] || fail "链接目标被修改"
ok "用户目录是符号链接时拒绝运行"
rm "$USER_DIR"

# ---- 8. 部署失败：返回非零且不报告成功 ----
mkdir -p "$USER_DIR"
if DEPLOYER_FAIL=1 "$SETUP" >"$TMP/stdout" 2>/dev/null; then
    fail "部署失败时不应返回 0"
fi
grep -q "部署完成" "$TMP/stdout" && fail "部署失败时不应输出成功信息"
ok "rime_deployer 失败时返回非零"

# ---- 9. 预置 .tmp 符号链接：mktemp 不使用可预测文件名，链接目标不受影响 ----
rm -rf "$USER_DIR"
mkdir -p "$USER_DIR"
for name in default.yaml.tmp my_words.dict.yaml.tmp .my-ibus-rime-ice-default.sha256.tmp; do
    ln -s "$TMP/other/victim.yaml" "$USER_DIR/$name"
done
"$SETUP" >/dev/null 2>&1
[ "$(cat "$TMP/other/victim.yaml")" = "victim" ] || fail "预置 .tmp 链接的目标被修改"
[ -L "$USER_DIR/default.yaml.tmp" ] || fail "预置的 .tmp 链接应原样保留"
ok "预置的 .tmp 符号链接不会被写入"

assert_same "$USER_DIR/lua/lunar.db" "$RIME_ICE_SHARED_DIR/lua/lunar.db"
rm "$USER_DIR/lua/lunar.db"
echo personal > "$USER_DIR/lua/lunar.db"
ENGINE=libpinyin LEARNING=false "$SETUP" >"$TMP/stdout" 2>"$TMP/stderr"
grep -q libpinyin "$TMP/stdout" || fail "未报告当前引擎"
grep -q '禁用主拼音词频学习' "$TMP/stderr" || fail "未报告用户关闭学习"
grep -qx personal "$USER_DIR/lua/lunar.db" || fail "覆盖了用户农历库"
ok "链接系统农历库，保留个人数据库并报告引擎和学习状态"

if EMPTY_TABLE=1 "$SETUP" >"$TMP/stdout" 2>/dev/null; then
    fail "空词典应失败"
fi
ok "部署器返回成功但主词典为空时失败"

rm -r "$USER_DIR/lua"
ln -s "$TMP/other" "$USER_DIR/lua"
if "$SETUP" >/dev/null 2>&1; then fail "不应写入链接目录"; fi
assert_absent "$TMP/other/lunar.db"
rm "$USER_DIR/lua"
ok "拒绝通过 lua 目录链接写入"

# ---- 10. 缺少共享数据：在创建任何文件前失败 ----
rm "$RIME_ICE_SHARED_DIR/rime_ice.dict.yaml"
if "$SETUP" >/dev/null 2>&1; then
    fail "缺少主词典时应失败"
fi
ok "缺少共享数据时失败"

echo "全部 $PASS 项测试通过"

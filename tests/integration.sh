#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_NAME="my-ibus-rime-ice"
TEST_USER="${RIME_TEST_USER:-rimeuser}"

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C.UTF-8

log() {
  printf '\n==> %s\n' "$*"
}

fail() {
  printf 'integration: %s\n' "$*" >&2
  exit 1
}

user_dir=""
tmp_dir=""

cleanup() {
  local status=$?
  if (( status != 0 )); then
    printf '\nIntegration failed with exit status %s\n' "$status" >&2
    dpkg-query -W -f='${Package} ${Status} ${Version}\n' "$PACKAGE_NAME" \
      2>/dev/null || true
    if [[ -n "$user_dir" && -d "$user_dir" ]]; then
      find "$user_dir" -maxdepth 3 -type f \
        -printf '  %p (%s bytes)\n' 2>/dev/null | LC_ALL=C sort || true
    fi
  fi
  if [[ -n "$tmp_dir" && -d "$tmp_dir" ]]; then
    rm -rf -- "$tmp_dir"
  fi
  return "$status"
}
trap cleanup EXIT

if (( $# > 1 )); then
  printf 'Usage: %s [path/to/package.deb]\n' "$0" >&2
  exit 2
fi

if (( $# == 1 )); then
  deb_path="$1"
elif [[ -n "${DEB_PATH:-}" ]]; then
  deb_path="$DEB_PATH"
else
  shopt -s nullglob
  candidates=("$ROOT_DIR"/dist/*.deb)
  shopt -u nullglob
  if (( ${#candidates[@]} != 1 )); then
    fail "pass a .deb path or leave exactly one package in dist/"
  fi
  deb_path="${candidates[0]}"
fi

[[ -f "$deb_path" ]] || fail "package does not exist: $deb_path"
deb_path="$(readlink -f -- "$deb_path")"

[[ "$(id -u)" -eq 0 ]] ||
  fail "run as root so package installation and uninstall can be tested"

for tool in apt-get bash dpkg dpkg-deb dpkg-query find getent grep id mktemp \
  readlink runuser sed sha256sum sort tar useradd; do
  command -v "$tool" >/dev/null 2>&1 || fail "required command not found: $tool"
done

if [[ "$(dpkg-query -W -f='${Status}' "$PACKAGE_NAME" 2>/dev/null || true)" == \
  "install ok installed" ]]; then
  fail "$PACKAGE_NAME is already installed; run the test in a clean environment"
fi

tmp_dir="$(mktemp -d)"
archive="$tmp_dir/data.tar"
contents="$tmp_dir/contents.txt"

log "Inspecting package metadata and payload"
package="$(dpkg-deb -f "$deb_path" Package)"
original_version="$(dpkg-deb -f "$deb_path" Version)"
installed_size="$(dpkg-deb -f "$deb_path" Installed-Size)"
[[ "$installed_size" =~ ^[1-9][0-9]*$ ]] || fail "missing or invalid Installed-Size"
architecture="$(dpkg-deb -f "$deb_path" Architecture)"
depends="$(dpkg-deb -f "$deb_path" Depends)"

[[ "$package" == "$PACKAGE_NAME" ]] ||
  fail "expected package $PACKAGE_NAME, found ${package:-<empty>}"
[[ -n "$original_version" ]] || fail "package Version is empty"
[[ "$architecture" == "all" ]] ||
  fail "expected Architecture: all, found ${architecture:-<empty>}"

for dependency in ibus-rime librime-bin librime-plugin-lua; do
  if ! grep -Eq "(^|[,|[:space:]])${dependency}([[:space:]]*([,(<]|$))" \
    <<<"$depends"; then
    fail "Depends is missing required package: $dependency"
  fi
done

provides="$(dpkg-deb -f "$deb_path" Provides 2>/dev/null || true)"
if grep -Eq '(^|[,|[:space:]])librime-data([[:space:]]*([,(<]|$))' \
  <<<"$provides"; then
  fail "package must not provide real package librime-data"
fi

for field in Conflicts Breaks Replaces; do
  value="$(dpkg-deb -f "$deb_path" "$field" 2>/dev/null || true)"
  [[ -z "${value//[[:space:]]/}" ]] ||
    fail "unexpected $field field in package metadata: $value"
done

dpkg-deb --fsys-tarfile "$deb_path" >"$archive"
tar -tf "$archive" | sed 's#^\./##' >"$contents"

if grep -Eq '^/|(^|/)\.\.(/|$)' "$contents"; then
  fail "package contains an absolute path or parent-directory traversal"
fi

require_package_path() {
  grep -Fxq "$1" "$contents" || fail "package is missing required path: $1"
}

for path in \
  usr/bin/rime-ice-setup \
  usr/share/doc/my-ibus-rime-ice/copyright \
  usr/share/doc/my-ibus-rime-ice/UPSTREAM_COMMIT \
  usr/share/my-ibus-rime-ice/default.yaml \
  usr/share/my-ibus-rime-ice/default.custom.yaml \
  usr/share/rime-data/custom_phrase.txt \
  usr/share/rime-data/cn_dicts/yeecean_daily.dict.yaml \
  usr/share/rime-data/cn_dicts/yeecean_tech.dict.yaml \
  usr/share/rime-data/lua/lunar.db \
  usr/share/rime-data/melt_eng.dict.yaml \
  usr/share/rime-data/melt_eng.schema.yaml \
  usr/share/rime-data/radical_pinyin.dict.yaml \
  usr/share/rime-data/radical_pinyin.schema.yaml \
  usr/share/rime-data/rime_ice.dict.yaml \
  usr/share/rime-data/rime_ice.schema.yaml \
  usr/share/rime-data/symbols_caps_v.yaml \
  usr/share/rime-data/symbols_v.yaml; do
  require_package_path "$path"
done

for directory in cn_dicts en_dicts lua opencc; do
  if ! grep -Eq "^usr/share/rime-data/${directory}/.+" "$contents"; then
    fail "package runtime directory is missing or empty: $directory"
  fi
done

if grep -Eq \
  '(^|/)(\.git|others|packaging)/|(^|/)my_words\.dict\.yaml$|\.userdb(/|$)|^(home|root)/' \
  "$contents"; then
  fail "package contains upstream development files or user-owned data"
fi

rime_ice_dict="$tmp_dir/rime_ice.dict.yaml"
tar -xOf "$archive" ./usr/share/rime-data/rime_ice.dict.yaml >"$rime_ice_dict"
if ! grep -Eq '^[[:space:]]*-[[:space:]]+my_words([[:space:]]+#.*)?[[:space:]]*$' \
  "$rime_ice_dict"; then
  fail "rime_ice.dict.yaml does not import the personal my_words dictionary"
fi
for table in yeecean_daily yeecean_tech; do
  if ! grep -Eq "^[[:space:]]*-[[:space:]]+cn_dicts/${table}([[:space:]]+#.*)?[[:space:]]*$" \
    "$rime_ice_dict"; then
    fail "rime_ice.dict.yaml does not import cn_dicts/${table}"
  fi
done

log "Installing declared runtime dependencies"
apt-get install -y --no-install-recommends \
  ibus-rime librime-bin librime-plugin-lua

if [[ "$(dpkg-query -W -f='${Status}' "$PACKAGE_NAME" 2>/dev/null || true)" == \
  "install ok installed" ]]; then
  fail "$PACKAGE_NAME was unexpectedly installed as a dependency"
fi

log "Checking for file ownership conflicts"
while IFS= read -r path; do
  [[ -n "$path" && "$path" != */ ]] || continue
  owner="$(dpkg-query -S "/$path" 2>/dev/null || true)"
  if [[ -n "$owner" ]]; then
    fail "package file conflicts with an installed package: /$path -> $owner"
  fi
done <"$contents"

log "Installing $deb_path with apt"
apt-get install -y --no-install-recommends "$deb_path"

[[ "$(dpkg-query -W -f='${Status}' "$PACKAGE_NAME")" == "install ok installed" ]] ||
  fail "package is not installed after apt install"
[[ "$(dpkg-query -W -f='${Version}' "$PACKAGE_NAME")" == "$original_version" ]] ||
  fail "installed package version does not match the tested artifact"

command -v rime_deployer >/dev/null 2>&1 ||
  fail "rime_deployer is unavailable after installing dependencies"
[[ -x /usr/bin/rime-ice-setup ]] || fail "rime-ice-setup is not executable"
grep -Eq '^[[:space:]]*-[[:space:]]+my_words([[:space:]]+#.*)?[[:space:]]*$' \
  /usr/share/rime-data/rime_ice.dict.yaml ||
  fail "installed rime_ice.dict.yaml lost the my_words import"

if ! id -u "$TEST_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash "$TEST_USER"
fi
IFS=: read -r _ _ _ _ _ test_home _ < <(getent passwd "$TEST_USER")
[[ -n "$test_home" && -d "$test_home" ]] ||
  fail "test user has no usable home directory"

run_as_user() {
  runuser -u "$TEST_USER" -- env \
    HOME="$test_home" \
    USER="$TEST_USER" \
    LOGNAME="$TEST_USER" \
    XDG_CONFIG_HOME="$test_home/.config" \
    PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    "$@"
}

log "Deploying installed package as ordinary user $TEST_USER"
run_as_user /usr/bin/rime-ice-setup

user_dir="$test_home/.config/ibus/rime"
build_dir="$user_dir/build"
for file in default.yaml default.custom.yaml my_words.dict.yaml; do
  [[ -s "$user_dir/$file" ]] || fail "user setup did not create non-empty $file"
done
grep -Fq 'schema: rime_ice' "$user_dir/default.custom.yaml" ||
  fail "default.custom.yaml does not select rime_ice"

for artifact in rime_ice.prism.bin rime_ice.table.bin; do
  [[ -s "$build_dir/$artifact" ]] ||
    fail "real Rime deployment did not produce build/$artifact"
done

if [[ -n "$(find "$user_dir" ! -user "$TEST_USER" -print -quit)" ]]; then
  fail "user deployment directory contains files not owned by $TEST_USER"
fi

[[ "$user_dir/lua/lunar.db" -ef /usr/share/rime-data/lua/lunar.db ]] ||
  fail "fresh deployment did not link the packaged lunar database"
awk '
  /^[^ ]/ { main = ($0 == "translator:") }
  main && /^  enable_user_dict: true$/ { enabled = 1 }
  END { exit !enabled }
' "$build_dir/rime_ice.schema.yaml" || fail "main translator learning is not enabled"

log "Running enhanced-table candidate regression"
run_as_user bash "$ROOT_DIR/tests/candidates.sh"

log "Adding personal dictionary, custom config, and user-database sentinel"
personal_dict="$user_dir/my_words.dict.yaml"
custom_config="$user_dir/default.custom.yaml"
userdb_dir="$user_dir/rime_ice.userdb"
userdb_sentinel="$userdb_dir/ci-upgrade.sentinel"

run_as_user bash -c \
  'printf "%s\t%s\t%s\n" "$1" "$2" "$3" >> "$4"' \
  ci-personal-word '持续集成保护词' 'chi xu ji cheng bao hu ci' '999' \
  "$personal_dict"
run_as_user bash -c 'printf "\n# ci-upgrade-protection\n" >> "$1"' \
  ci-custom-config "$custom_config"
run_as_user mkdir -p "$userdb_dir"
run_as_user bash -c 'printf "%s\n" "ci-userdb-protection" > "$1"' \
  ci-userdb-sentinel "$userdb_sentinel"

read -r personal_hash _ < <(sha256sum "$personal_dict")
read -r custom_hash _ < <(sha256sum "$custom_config")
read -r userdb_hash _ < <(sha256sum "$userdb_sentinel")

assert_preserved() {
  local path="$1"
  local expected="$2"
  local current
  read -r current _ < <(sha256sum "$path")
  [[ "$current" == "$expected" ]] ||
    fail "personal data changed or disappeared: $path"
}

log "Building a higher-version package for upgrade testing"
upgrade_root="$tmp_dir/upgrade-root"
upgraded_deb="$tmp_dir/${PACKAGE_NAME}_${original_version}+ciupgrade1_all.deb"
upgrade_version="${original_version}+ciupgrade1"

dpkg --compare-versions "$upgrade_version" gt "$original_version" ||
  fail "could not construct a higher package version"
dpkg-deb --raw-extract "$deb_path" "$upgrade_root"
control_file="$upgrade_root/DEBIAN/control"
[[ "$(grep -c '^Version:' "$control_file")" -eq 1 ]] ||
  fail "could not uniquely locate Version in DEBIAN/control"
sed -i -E "s/^Version:[[:space:]]*.*/Version: ${upgrade_version}/" "$control_file"
grep -Fxq "Version: $upgrade_version" "$control_file" ||
  fail "failed to set the upgrade package version"
dpkg-deb --build --root-owner-group "$upgrade_root" "$upgraded_deb"

log "Upgrading package with apt"
apt-get install -y --no-install-recommends "$upgraded_deb"
[[ "$(dpkg-query -W -f='${Version}' "$PACKAGE_NAME")" == "$upgrade_version" ]] ||
  fail "package version did not advance during upgrade"

assert_preserved "$personal_dict" "$personal_hash"
assert_preserved "$custom_config" "$custom_hash"
assert_preserved "$userdb_sentinel" "$userdb_hash"

log "Re-deploying upgraded package as ordinary user $TEST_USER"
run_as_user rm -f "$build_dir/rime_ice.prism.bin" "$build_dir/rime_ice.table.bin"
run_as_user /usr/bin/rime-ice-setup

for artifact in rime_ice.prism.bin rime_ice.table.bin; do
  [[ -s "$build_dir/$artifact" ]] ||
    fail "upgrade redeploy did not regenerate build/$artifact"
done
assert_preserved "$personal_dict" "$personal_hash"
assert_preserved "$custom_config" "$custom_hash"
assert_preserved "$userdb_sentinel" "$userdb_hash"
grep -Fq '持续集成保护词' "$personal_dict" ||
  fail "personal dictionary entry disappeared during upgrade"
if [[ -n "$(find "$user_dir" ! -user "$TEST_USER" -print -quit)" ]]; then
  fail "files created during upgrade redeploy are not owned by $TEST_USER"
fi

log "Removing package and verifying personal data remains"
apt-get remove -y "$PACKAGE_NAME"
if [[ "$(dpkg-query -W -f='${Status}' "$PACKAGE_NAME" 2>/dev/null || true)" == \
  "install ok installed" ]]; then
  fail "package is still installed after apt remove"
fi

for path in \
  /usr/bin/rime-ice-setup \
  /usr/share/my-ibus-rime-ice/default.yaml \
  /usr/share/rime-data/rime_ice.dict.yaml \
  /usr/share/rime-data/rime_ice.schema.yaml; do
  [[ ! -e "$path" ]] || fail "package file remains after removal: $path"
done

assert_preserved "$personal_dict" "$personal_hash"
assert_preserved "$custom_config" "$custom_hash"
assert_preserved "$userdb_sentinel" "$userdb_hash"
grep -Fq '持续集成保护词' "$personal_dict" ||
  fail "personal dictionary entry was removed with the package"

printf '\nIntegration tests passed\n'

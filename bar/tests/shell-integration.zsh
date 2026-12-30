#!/usr/bin/env zsh

emulate -L zsh
setopt errexit nounset pipefail

SCRIPT_DIR=${0:A:h}
REPO_ROOT=${SCRIPT_DIR:h:h}

fail() {
  print -u2 -- "FAIL: $*"
  exit 1
}

assert_eq() {
  local actual=$1
  local expected=$2
  local message=$3
  [[ "$actual" == "$expected" ]] || fail "$message (expected '$expected', got '$actual')"
}

assert_no_match() {
  local command=$1
  local output
  if output=$(classify_activity "$command"); then
    fail "expected '$command' to be ignored, got '$output'"
  fi
}

assert_file_contains() {
  local path=$1
  local needle=$2
  local content
  content=$(<"$path")
  [[ "$content" == *"$needle"* ]] || fail "expected '$needle' in $path"
}

assert_file_lacks() {
  local path=$1
  local needle=$2
  local content
  content=$(<"$path")
  if [[ "$content" == *"$needle"* ]]; then
    fail "did not expect '$needle' in $path"
  fi
}

wait_for_lines() {
  local path=$1
  local expected=$2
  local attempt
  local content
  local -a lines

  for attempt in {1..100}; do
    if [[ -f "$path" ]]; then
      content=$(<"$path")
      lines=("${(@f)content}")
      if (( ${#lines} >= expected )); then
        return 0
      fi
    fi
    /usr/bin/sleep 0.05
  done

  fail "timed out waiting for $expected lines in $path"
}

tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT

log_file="$tmpdir/vigil.log"
mkdir -p "$tmpdir/bin"
config_home="$tmpdir/config"
config_dir="$config_home/vigil"
config_path="$config_dir/config.toml"
mkdir -p "$config_dir"

cat >"$config_path" <<'EOF'
[[command_activity.allowlist]]
label = "Cargo build"
prefixes = ["cargo build"]

[[command_activity.allowlist]]
label = "Cargo test"
prefixes = ["cargo test"]

[[command_activity.allowlist]]
label = "Cargo run"
prefixes = ["cargo run"]

[[command_activity.allowlist]]
label = "npm test"
prefixes = ["npm test"]

[[command_activity.allowlist]]
label = "pnpm test"
prefixes = ["pnpm test"]

[[command_activity.allowlist]]
label = "Pytest"
prefixes = ["pytest"]

[[command_activity.allowlist]]
label = "Make"
prefixes = ["make"]

[[command_activity.allowlist]]
label = "Cargo nextest"
prefixes = ["cargo nextest"]
EOF

cat >"$tmpdir/bin/vigil" <<'EOF'
#!/usr/bin/env zsh
if [[ "$1" == "--config" && "$3" == "activity" && "$4" == "shell-rules" ]]; then
  [[ "$2" == "$EXPECTED_VIGIL_CONFIG" ]] || exit 9
  print -r -- "$2" >>"$VIGIL_RULE_LOG"
  case "$(<"$2")" in
    *TestPy*) print -rn -- $'TestPy\0pytest\0'; exit 0 ;;
    *invalid*) exit 7 ;;
  esac
  print -rn -- $'Cargo build\0cargo build\0Cargo test\0cargo test\0Cargo run\0cargo run\0npm test\0npm test\0pnpm test\0pnpm test\0Pytest\0pytest\0Make\0make\0Cargo nextest\0cargo nextest\0'
  exit 0
fi
print -r -- "$*" >>"$VIGIL_LOG_FILE"
EOF
chmod +x "$tmpdir/bin/vigil"

export PATH="$tmpdir/bin:$PATH"
export VIGIL_LOG_FILE="$log_file"
export VIGIL_RULE_LOG="$tmpdir/rules.log"
export XDG_CONFIG_HOME="$config_home"
export EXPECTED_VIGIL_CONFIG="$config_path"

source "$REPO_ROOT/bar/shell-integration.zsh"

for attempt in {1..100}; do
  __vigil_preexec "git status"
done
assert_eq "$(<"$VIGIL_RULE_LOG")" "$config_path" "unmatched commands should load the rules just once"
assert_eq "$#__vigil_activity_rules" "16" "the parent shell should retain all eight rules"
[[ ! -e "$log_file" ]] || fail "unmatched commands should not send any activity"

assert_eq "$(classify_activity 'cargo nextest run')" "Cargo nextest" "cargo nextest should come from configured allowlist"
assert_eq "$(classify_activity 'cargo test -- --nocapture')" "Cargo test" "cargo test should map to Cargo test"
assert_eq "$(classify_activity 'pytest -k secret')" "Pytest" "pytest should map to Pytest"
assert_no_match "git status"

cd "$tmpdir"
__vigil_preexec "pytest -k secret"
wait_for_lines "$log_file" 1
setopt noerrexit
command sh -c 'exit 23'
__vigil_precmd
setopt errexit

wait_for_lines "$log_file" 2

log_lines=("${(@f)$(<"$log_file")}")
start_line=${log_lines[1]}
finish_line=${log_lines[2]}

assert_file_contains "$log_file" "activity start"
assert_file_contains "$log_file" "activity finish"
assert_file_contains "$log_file" "Pytest"
assert_file_contains "$log_file" "$tmpdir"
assert_file_contains "$log_file" "23"
assert_file_lacks "$log_file" "pytest -k secret"
assert_file_lacks "$log_file" "secret"

start_id=${${(z)start_line}[4]}
finish_id=${${(z)finish_line}[4]}
[[ -n "$start_id" ]] || fail "expected a generated start id"
assert_eq "$start_id" "$finish_id" "start and finish should use the same activity id"

# An editor can atomically replace a file with the same size and timestamp.
sed 's/Pytest/TestPy/' "$config_path" > "$config_path.new"
touch -r "$config_path" "$config_path.new"
mv "$config_path.new" "$config_path"
__vigil_preexec "pytest -q"
wait_for_lines "$log_file" 3
true
__vigil_precmd
wait_for_lines "$log_file" 4
assert_eq "$(<"$VIGIL_RULE_LOG")" "$config_path"$'\n'"$config_path" "one initial load and one reload after replacement"
log_lines=("${(@f)$(<"$log_file")}")
second_id=${${(z)log_lines[3]}[4]}
[[ "$second_id" != "$start_id" ]] || fail "new activity needs a new id"
assert_file_contains "$log_file" "activity start --id $second_id --label TestPy"
assert_file_contains "$log_file" "activity finish --id $second_id --exit-code 0"

# A missing or malformed configuration must drop old rules and recover.
print -r -- invalid > "$config_path"
__vigil_preexec "pytest"
assert_eq "$#__vigil_activity_rules" 0 "do not retain invalidated rules"
rm "$config_path"
__vigil_preexec "pytest"
assert_eq "$#__vigil_activity_rules" 0 "do not use rules from a removed config"
print -r -- TestPy > "$config_path"
__vigil_preexec "git status"
assert_eq "$#__vigil_activity_rules" 2 "reload when config returns"

# Switching XDG directories must also reload when both paths resolve to the
# same file, with matching metadata.
export XDG_CONFIG_HOME="$tmpdir/alternate"
mkdir -p "$XDG_CONFIG_HOME"
ln -s "$config_dir" "$XDG_CONFIG_HOME/vigil"
export EXPECTED_VIGIL_CONFIG="$XDG_CONFIG_HOME/vigil/config.toml"
__vigil_preexec "git status"
assert_file_contains "$VIGIL_RULE_LOG" "$EXPECTED_VIGIL_CONFIG"

print -- "PASS"

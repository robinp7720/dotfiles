#!/usr/bin/env zsh

autoload -Uz add-zsh-hook
zmodload -F zsh/stat b:zstat || return 1

typeset -g __vigil_activity_counter=0
typeset -g __vigil_current_activity_id=""
typeset -g __vigil_activity_rules_config_path=""
typeset -g __vigil_activity_rules_signature=""
typeset -ga __vigil_activity_rules=()

__vigil_ensure_activity_rules() {
  emulate -L zsh

  local config_path="${XDG_CONFIG_HOME:-$HOME/.config}/vigil/config.toml"
  local -A info
  local -a modified
  # Apply string formatting only to mtime. Formatting the whole stat record
  # would look up user and group names for every interactive command.
  if ! zstat -H info -- "$config_path" 2>/dev/null ||
     ! zstat -A modified -F '%s.%N' +mtime -- "$config_path" 2>/dev/null; then
    __vigil_activity_rules_config_path=""
    __vigil_activity_rules=()
    return 1
  fi

  # Follow symlinks. Inode catches atomic saves even if size and mtime match.
  local signature="$info[device]:$info[inode]:$info[size]:$modified[1]:$info[ctime]"
  if [[ "$__vigil_activity_rules_config_path" == "$config_path" &&
        "$__vigil_activity_rules_signature" == "$signature" ]]; then
    return 0
  fi

  # Clear old permissions before attempting to parse changed configuration.
  # A broken file stays disabled until it changes again.
  __vigil_activity_rules_config_path="$config_path"
  __vigil_activity_rules_signature="$signature"
  __vigil_activity_rules=()
  local raw
  raw=$(command vigil --config "$config_path" activity shell-rules 2>/dev/null) || return 1
  # Zsh preserves embedded NULs. Expect label/prefix pairs and a final delimiter.
  local -a rules=("${(@0)raw}")
  [[ -z "${rules[-1]}" ]] || return 1
  rules[-1]=()
  (( $#rules % 2 == 0 )) || return 1
  __vigil_activity_rules=("${rules[@]}")
}

__vigil_match_activity() {
  emulate -L zsh
  setopt extendedglob

  local command=${1##[[:space:]]##}
  local label prefix
  REPLY=""
  __vigil_ensure_activity_rules || return 1

  for label prefix in "${__vigil_activity_rules[@]}"; do
    if [[ "$command" == "$prefix" || "$command" == "$prefix"\ * ]]; then
      REPLY="$label"
      return 0
    fi
  done
  return 1
}

classify_activity() {
  local REPLY
  __vigil_match_activity "$1" || return 1
  print -r -- "$REPLY"
}

__vigil_preexec() {
  emulate -L zsh

  # Keep the cache in the interactive parent shell across commands.
  local REPLY
  __vigil_match_activity "$1" || return 0

  (( __vigil_activity_counter += 1 ))
  __vigil_current_activity_id="${$}-${__vigil_activity_counter}"

  (
    command vigil activity start \
      --id "$__vigil_current_activity_id" \
      --label "$REPLY" \
      --cwd "$PWD" \
      </dev/null >/dev/null 2>&1 &
  )
}

__vigil_precmd() {
  local exit_code=$?
  emulate -L zsh
  local activity_id=$__vigil_current_activity_id

  [[ -n "$activity_id" ]] || return 0
  __vigil_current_activity_id=""

  (
    command vigil activity finish \
      --id "$activity_id" \
      --exit-code "$exit_code" \
      </dev/null >/dev/null 2>&1 &
  )
}

if [[ -o interactive ]] && command -v vigil >/dev/null 2>&1; then
  __vigil_ensure_activity_rules || true
  add-zsh-hook preexec __vigil_preexec
  add-zsh-hook precmd __vigil_precmd
fi

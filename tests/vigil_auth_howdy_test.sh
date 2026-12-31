#!/usr/bin/env bash
# Exercise the real PAM parser and selector without loading Howdy or checking passwords.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
src="$root/tools/vigil-auth/howdy"
stage="$(mktemp -d)"
trap 'rm -r -- "$stage"' EXIT

cc -Wall -Wextra -Werror -fPIC -shared "$src/pam_vigil_choice.c" -lpam -o "$stage/choice.so"
cat > "$stage/check.c" <<'C'
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int questions;
static int answer(int count, const struct pam_message **msgs,
                  struct pam_response **responses, void *data) {
    if (count != 1 || msgs[0]->msg_style != PAM_PROMPT_ECHO_ON ||
        strcmp(msgs[0]->msg, "Use Howdy face recognition? [y/N]") != 0)
        return PAM_CONV_ERR;
    questions++;
    if (!strcmp(data, "cancel")) return PAM_CONV_ERR;
    *responses = calloc(1, sizeof **responses);
    (*responses)->resp = strdup(data);
    return PAM_SUCCESS;
}

int main(int argc, char **argv) {
    if (argc != 6) return 2;
    pam_handle_t *pamh = NULL;
    struct pam_conv conv = {answer, argv[3]};
    int result = pam_start_confdir("polkit-1", argv[2], &conv, argv[1], &pamh);
    if (result != PAM_SUCCESS) return 2;
    result = pam_authenticate(pamh, 0);
    if (result == PAM_SUCCESS) result = pam_acct_mgmt(pamh, 0);
    pam_end(pamh, result);
    if ((result == PAM_SUCCESS) != atoi(argv[4]) || questions != atoi(argv[5])) {
        fprintf(stderr, "PAM result %d, questions %d\n", result, questions);
        return 1;
    }
    return 0;
}
C
cc -Wall -Wextra -Werror "$stage/check.c" -lpam -o "$stage/check"

check() {
  local user="$1" choice="$2" preauth="$3" face="$4" password="$5" account="$6"
  local expect="$7" questions="$8" selector="${9:-choice.so}"
  # Only the per-test configuration is read. All authorizers are test doubles.
  sed -e "s|pam_vigil_choice.so|$stage/$selector|" \
    -e "s|pam_faillock.so preauth silent|pam_$preauth.so|" \
    -e "s|pam_howdy.so|pam_$face.so|" "$src/polkit-1" > "$stage/polkit-1"
  printf 'auth required pam_%s.so\naccount required pam_%s.so\n' \
    "$password" "$account" > "$stage/system-auth"
  "$stage/check" "$stage" "$user" "$choice" "$expect" "$questions"
}

check robin y permit permit deny permit 1 1
check robin y permit deny deny permit 0 1
check robin y permit deny permit permit 1 1
check robin y permit missing permit permit 1 1
check robin y permit permit deny deny 0 1
check robin y deny permit deny permit 0 0
check robin y permit permit deny permit 0 0 missing.so
check root y permit permit deny permit 0 0
check root y permit permit permit permit 1 0
for response in n '' yes cancel; do
  check robin "$response" permit permit deny permit 0 1
  check robin "$response" permit deny permit permit 1 1
done

# Parse the candidate drop-in without changing the running system manager.
unit_dir="$stage/units/polkit-agent-helper@.service.d"
mkdir -p "$unit_dir"
cp "$src/50-vigil-howdy.conf" "$unit_dir/"
if [[ -f /usr/lib/systemd/system/polkit-agent-helper@.service ]]; then
  SYSTEMD_UNIT_PATH="$stage/units:" SYSTEMD_LOG_LEVEL=debug \
    systemd-analyze verify --man=no polkit-agent-helper@vigil.service >"$stage/verify" 2>&1
  device="$(awk -F'[= ]' '/^DeviceAllow=/{print $2}' "$src/50-vigil-howdy.conf")"
  grep -Fq "BindPaths: -$device:$device:rbind" "$stage/verify"
  grep -Fq "DeviceAllow: $device rw" "$stage/verify"
fi
echo 'Polkit method selection, fallback, account checks and camera path verified.'

// A Polkit conversation question, never a credential check. This module
// deliberately never returns PAM_SUCCESS, even if configured by itself.
#include <security/pam_ext.h>
#include <security/pam_modules.h>
#include <stdlib.h>
#include <string.h>

int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void)argc;
    (void)argv;
    if (flags & PAM_SILENT)
        return PAM_AUTH_ERR;

    char *answer = NULL;
    int result = pam_prompt(pamh, PAM_PROMPT_ECHO_ON, &answer,
                            "Use Howdy face recognition? [y/N]");
    int face = result == PAM_SUCCESS && answer && strcmp(answer, "y") == 0;
    if (answer) {
        explicit_bzero(answer, strlen(answer));
        free(answer);
    }
    // Only the explicit choice continues to pam_howdy. Any other response
    // skips the scan and hands authentication to the normal password stack.
    return face ? PAM_IGNORE : PAM_AUTH_ERR;
}

int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void)pamh;
    (void)flags;
    (void)argc;
    (void)argv;
    return PAM_IGNORE;
}

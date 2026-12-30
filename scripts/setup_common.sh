#!/usr/bin/env bash
# Sourced by both setup entry points so they select the same hardware support.
set -euo pipefail

case "${INSTALL_TPM_FIDO:-auto}" in
  auto)
    tpm_fido=0
    if [[ -c /dev/tpmrm0 ]]; then tpm_fido=1; fi
    ;;
  0|1) tpm_fido="$INSTALL_TPM_FIDO" ;;
  *) echo "INSTALL_TPM_FIDO must be auto, 0 or 1" >&2; exit 2 ;;
esac

# Keep temporary builds independent of the user's shared makepkg directories.
makepkg_in_stage() (
  cd -- "$1"
  shift
  export PKGDEST="$PWD" BUILDDIR="$PWD" SRCDEST="$PWD"
  makepkg "$@"
)

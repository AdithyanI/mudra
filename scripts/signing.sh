# Sourced by the build and release scripts. Sets `identity` to the Developer ID
# to sign with, or to "-" for an ad hoc signature when this Mac has none.
#
# Where the signing material lives is this Mac's business, so it is read from
# release.local.env (untracked; see release.env.example), never from the repo.

[[ -f release.local.env ]] && source release.local.env

identity=${MUDRA_SIGNING_IDENTITY:--}
if [[ -n "${MUDRA_SIGNING_KEYCHAIN:-}" && -f "${MUDRA_SIGNING_KEYCHAIN}" ]]; then
  if [[ -f "${MUDRA_SIGNING_KEYCHAIN_PASSWORD_FILE:-}" ]]; then
    security unlock-keychain -p "$(tr -d '\n' <"$MUDRA_SIGNING_KEYCHAIN_PASSWORD_FILE")" "$MUDRA_SIGNING_KEYCHAIN" || true
  fi
  if [[ "$identity" == - ]]; then
    found=$(security find-identity -v -p codesigning "$MUDRA_SIGNING_KEYCHAIN" | awk '/Developer ID Application/ {print $2; exit}')
    [[ -n "$found" ]] && identity=$found
  fi
fi

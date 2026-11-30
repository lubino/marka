#!/usr/bin/env bash
# Code signing and notarization helpers, sourced by build-app.sh and package-dmg.sh.
#
# Identity (first match wins):
#   MARKA_SIGN_IDENTITY   explicit codesign identity; "-" forces ad-hoc signing
#   keychain              "Developer ID Application: ImplCode.com s.r.o. (TEAMID)", else any
#                         "Developer ID Application" identity
#   fallback              ad-hoc ("-"), as before - fine for local builds, blocked by Gatekeeper
#                         when downloaded
#
# Notarization (Developer ID builds only, used by package-dmg.sh):
#   MARKA_NOTARY_PROFILE  notarytool keychain profile (default "marka-notary"), created once with
#                         xcrun notarytool store-credentials marka-notary --apple-id … --team-id …
#   or an App Store Connect API key:
#   MARKA_NOTARY_KEY (path to AuthKey_XXXX.p8), MARKA_NOTARY_KEY_ID, MARKA_NOTARY_ISSUER
#   MARKA_NOTARIZE=0      skip notarization (local test packages only - never ship those)

MARKA_TEAM_NAME="ImplCode.com s.r.o."

marka_sign_identity() {
    if [[ -n "${MARKA_SIGN_IDENTITY:-}" ]]; then
        printf '%s' "$MARKA_SIGN_IDENTITY"
        return
    fi
    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    local line
    line="$(grep -F "Developer ID Application: ${MARKA_TEAM_NAME}" <<<"$identities" | head -1)"
    [[ -z "$line" ]] && line="$(grep -F "Developer ID Application:" <<<"$identities" | head -1)"
    if [[ -n "$line" ]]; then
        # `  1) <SHA-1> "Developer ID Application: Name (TEAMID)"` → the SHA-1 (unambiguous).
        awk '{print $2}' <<<"$line"
        return
    fi
    printf '%s' "-"
}

marka_is_developer_id() {
    [[ "$1" != "-" ]]
}

# marka_sign_app <Marka.app> <identity>
marka_sign_app() {
    local app="$1" identity="$2"
    if marka_is_developer_id "$identity"; then
        echo "==> Signing $(basename "$app") with Developer ID ($identity), hardened runtime…"
        # Hardened runtime (required for notarization) + secure timestamp. Marka needs no
        # entitlements: git and shell runs are plain child processes, no JIT, no Apple Events.
        codesign --force --options runtime --timestamp --sign "$identity" "$app"
    else
        echo "==> Ad-hoc signing $(basename "$app") (no Developer ID identity in the keychain)…"
        codesign --force --deep --sign - "$app"
    fi
    codesign --verify --deep --strict --verbose=2 "$app"
}

marka_notary_args() {
    if [[ -n "${MARKA_NOTARY_KEY:-}" ]]; then
        if [[ -z "${MARKA_NOTARY_KEY_ID:-}" || -z "${MARKA_NOTARY_ISSUER:-}" ]]; then
            echo "error: MARKA_NOTARY_KEY needs MARKA_NOTARY_KEY_ID and MARKA_NOTARY_ISSUER" >&2
            return 1
        fi
        printf '%s\n' --key "$MARKA_NOTARY_KEY" --key-id "$MARKA_NOTARY_KEY_ID" --issuer "$MARKA_NOTARY_ISSUER"
        return
    fi
    local profile="${MARKA_NOTARY_PROFILE:-marka-notary}"
    if ! xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
        echo "error: no notarization credentials. Store them once with:" >&2
        echo "  xcrun notarytool store-credentials $profile --apple-id <apple-id> --team-id <TEAMID>" >&2
        echo "or set MARKA_NOTARY_KEY / MARKA_NOTARY_KEY_ID / MARKA_NOTARY_ISSUER (API key)," >&2
        echo "or MARKA_NOTARIZE=0 for a local test package (Gatekeeper will block it)." >&2
        return 1
    fi
    printf '%s\n' --keychain-profile "$profile"
}

# marka_notarize <file.dmg|file.zip> - submits, waits, prints the log on failure.
marka_notarize() {
    local file="$1"
    local args=()
    local arg
    while IFS= read -r arg; do args+=("$arg"); done < <(marka_notary_args) || return 1
    [[ ${#args[@]} -gt 0 ]] || return 1
    echo "==> Notarizing $(basename "$file") (this usually takes a few minutes)…"
    local out
    out="$(xcrun notarytool submit "$file" "${args[@]}" --wait --output-format json)" || true
    local status id
    status="$(/usr/bin/plutil -extract status raw -o - - <<<"$out" 2>/dev/null || true)"
    id="$(/usr/bin/plutil -extract id raw -o - - <<<"$out" 2>/dev/null || true)"
    if [[ "$status" != "Accepted" ]]; then
        echo "error: notarization of $(basename "$file") ended with status '${status:-unknown}'" >&2
        echo "$out" >&2
        [[ -n "$id" ]] && xcrun notarytool log "$id" "${args[@]}" >&2 || true
        return 1
    fi
    echo "==> Notarized (submission $id)."
}

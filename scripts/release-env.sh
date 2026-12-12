# shellcheck shell=bash
#
# release-env.sh - Load owner-specific release configuration (sourced, not run).
#
# Values come from the environment or from the git-ignored
# scripts/release.local.env (copy scripts/release.local.env.example). The file
# is parsed as plain KEY=VALUE lines and never executed; only the keys below
# are accepted. Environment variables take precedence over the file.
#
#   load_release_env            load the file (if present)
#   require_release_env KEY...  fail closed if any KEY is unset or a placeholder

RELEASE_ENV_KEYS=(CODESIGN_IDENTITY APPLE_TEAM_ID NOTARY_KEYCHAIN_PROFILE)
RELEASE_ENV_FILE="${RELEASE_ENV_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/release.local.env}"

load_release_env() {
    local line key val k ok
    [[ -f "$RELEASE_ENV_FILE" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        if [[ ! "$line" =~ ^[[:space:]]*([A-Z_][A-Z0-9_]*)=(.*)$ ]]; then
            echo "error: malformed line in $RELEASE_ENV_FILE: $line" >&2; exit 2
        fi
        key="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
        ok=0; for k in "${RELEASE_ENV_KEYS[@]}"; do [[ "$k" == "$key" ]] && ok=1; done
        [[ $ok -eq 1 ]] || { echo "error: unsupported key '$key' in $RELEASE_ENV_FILE" >&2; exit 2; }
        # Strip one layer of matching quotes.
        if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
        [[ -n "${!key:-}" ]] || export "$key=$val"
    done < "$RELEASE_ENV_FILE"
}

require_release_env() {
    local key missing=()
    for key in "$@"; do
        if [[ -z "${!key:-}" || "${!key}" == *"<"*">"* ]]; then missing+=("$key"); fi
    done
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "error: missing release configuration: ${missing[*]}" >&2
        echo "       Set them in the environment or in $RELEASE_ENV_FILE" >&2
        echo "       (copy scripts/release.local.env.example; see docs/APPLE_SIGNING_AND_NOTARIZATION.md)." >&2
        exit 2
    fi
    export "$@"
}

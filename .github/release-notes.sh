#!/usr/bin/env bash

# Prints Markdown release notes for <tag>, built from commit subjects since the previous v* tag.
# Groups conventional prefixes: feat -> Features, fix -> Fixes, everything else -> Other.
# Uses GITHUB_SERVER_URL and GITHUB_REPOSITORY (set by GitHub Actions) for the compare link.

_tag="$1"
if [[ -z "${_tag}" ]]; then
    printf "Usage: %s <tag>\n" "${0##*/}" >&2
    exit 1
fi

git rev-parse -q --verify "refs/tags/${_tag}" >/dev/null || {
    printf "Error: Tag not found: %s\n" "${_tag}" >&2
    exit 1
}

_prev="$(git describe --tags --abbrev=0 --match 'v*' "${_tag}^" 2>/dev/null)"
_range="${_tag}"
[[ -n "${_prev}" ]] && _range="${_prev}..${_tag}"

_log="$(git log --no-merges --format='%h %s' "${_range}")" || {
    printf "Error: git log failed for %s\n" "${_range}" >&2
    exit 1
}

_feat=""
_fix=""
_other=""
while IFS= read -r _line; do
    [[ -z "${_line}" ]] && continue
    _h="${_line%% *}"
    _s="${_line#* }"
    case "${_s}" in
    feat:* | feat\(* | feat!*) _feat+="- ${_s#*: } (${_h})"$'\n' ;;
    fix:* | fix\(* | fix!*) _fix+="- ${_s#*: } (${_h})"$'\n' ;;
    *) _other+="- ${_s} (${_h})"$'\n' ;;
    esac
done <<<"${_log}"

[[ -n "${_feat}" ]] && printf "## Features\n\n%s\n" "${_feat}"
[[ -n "${_fix}" ]] && printf "## Fixes\n\n%s\n" "${_fix}"
[[ -n "${_other}" ]] && printf "## Other\n\n%s\n" "${_other}"
[[ -z "${_feat}${_fix}${_other}" ]] && printf "_No changes since %s._\n\n" "${_prev}"

if [[ -n "${_prev}" && -n "${GITHUB_SERVER_URL}" && -n "${GITHUB_REPOSITORY}" ]]; then
    printf "**Full changelog:** %s/%s/compare/%s...%s\n" "${GITHUB_SERVER_URL}" "${GITHUB_REPOSITORY}" "${_prev}" "${_tag}"
fi

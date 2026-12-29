#!/usr/bin/env bash

# Pure Bash remote installer for rcp
# Target: ~/.local/bin
# Source: the latest GitHub release (tagged, tested by CI), verified against its SHA256SUMS.

_base="https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest/download"
_target="${HOME}/.local/bin"

if [[ ! -d "${_target}" ]]; then
    mkdir -p "${_target}" || {
        printf "Error: Failed to create %s\n" "${_target}" >&2
        exit 1
    }
fi

_tmp="${_target}/.rcp.tmp.$$"
_sums="${_target}/.rcp.sums.$$"
trap 'rm -f "${_tmp}" "${_sums}"' EXIT

# macOS ships shasum, Linux and Termux ship sha256sum.
if command -v sha256sum >/dev/null 2>&1; then
    _hash_cmd=(sha256sum)
elif command -v shasum >/dev/null 2>&1; then
    _hash_cmd=(shasum -a 256)
else
    printf "Error: sha256sum or shasum is required to verify the download\n" >&2
    exit 1
fi

curl -fsSL "${_base}/rcp" -o "${_tmp}" || {
    printf "Error: Failed to download rcp\n" >&2
    exit 1
}

curl -fsSL "${_base}/SHA256SUMS" -o "${_sums}" || {
    printf "Error: Failed to download SHA256SUMS\n" >&2
    exit 1
}

# Reject anything that is not the script (e.g. a captive-portal or proxy HTML page served with 200).
_first=""
IFS= read -r _first <"${_tmp}"
if [[ "${_first}" != "#!/usr/bin/env bash" ]]; then
    printf "Error: Downloaded file is not the rcp script\n" >&2
    exit 1
fi

# Expected line format: "<sha256>  rcp"
_want=""
while read -r _h _name; do
    [[ "${_name}" == "rcp" ]] && _want="${_h}"
done <"${_sums}"
if [[ ! "${_want}" =~ ^[0-9a-f]{64}$ ]]; then
    printf "Error: SHA256SUMS has no valid entry for rcp\n" >&2
    exit 1
fi

_got="$("${_hash_cmd[@]}" "${_tmp}")" || {
    printf "Error: Failed to hash the download\n" >&2
    exit 1
}
_got="${_got%% *}"
if [[ "${_got}" != "${_want}" ]]; then
    printf "Error: Checksum mismatch for rcp (expected %s, got %s)\n" "${_want}" "${_got}" >&2
    exit 1
fi

chmod +x "${_tmp}" || {
    printf "Error: Failed to set permissions on rcp\n" >&2
    exit 1
}

mv -f "${_tmp}" "${_target}/rcp" || {
    printf "Error: Failed to install rcp\n" >&2
    exit 1
}

printf "Installed: rcp -> %s/rcp\n" "${_target}"

if [[ ":${PATH}:" != *":${_target}:"* ]]; then
    printf "\nWARNING: %s is not in PATH\n" "${_target}" >&2
    printf "Add to your shell config:\n" >&2
    printf "export PATH=\"%s:\$PATH\"\n" "${_target}" >&2
fi

printf "\nInstallation complete\n"

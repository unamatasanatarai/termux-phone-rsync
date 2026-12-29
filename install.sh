#!/usr/bin/env bash

# Pure Bash remote installer for rcp
# Target: ~/.local/bin

_url="https://raw.githubusercontent.com/unamatasanatarai/termux-phone-rsync/master/rcp"
_target="${HOME}/.local/bin"

if [[ ! -d "${_target}" ]]; then
    mkdir -p "${_target}" || {
        printf "Error: Failed to create %s\n" "${_target}" >&2
        exit 1
    }
fi

_tmp="${_target}/.rcp.tmp.$$"

curl -fsSL "${_url}" -o "${_tmp}" || {
    rm -f "${_tmp}"
    printf "Error: Failed to download rcp\n" >&2
    exit 1
}

# Reject anything that is not the script (e.g. a captive-portal or proxy HTML page served with 200).
_first=""
IFS= read -r _first <"${_tmp}"
if [[ "${_first}" != "#!/usr/bin/env bash" ]]; then
    rm -f "${_tmp}"
    printf "Error: Downloaded file is not the rcp script\n" >&2
    exit 1
fi

chmod +x "${_tmp}" || {
    rm -f "${_tmp}"
    printf "Error: Failed to set permissions on rcp\n" >&2
    exit 1
}

mv -f "${_tmp}" "${_target}/rcp" || {
    rm -f "${_tmp}"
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

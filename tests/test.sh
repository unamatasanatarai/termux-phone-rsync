#!/usr/bin/env bash

_repo_dir="$(cd "${0%/*}/.." && pwd)"
_bash_bin="$(command -v bash)"

_tmp_root=$(mktemp -d)
trap 'rm -rf "${_tmp_root}"' EXIT

# Run from the temp root so relative paths in any test can never touch the repo.
cd "${_tmp_root}" || exit 1

# Mock ssh first in PATH for the whole run: no test may open a real connection.
# It logs one argument per line and exits with the code stored in ssh_exit (default 1 = "not a file").
_ssh_bin="${_tmp_root}/ssh_bin"
mkdir -p "${_ssh_bin}"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"%s/ssh_args.txt"\n_ec=1\n[[ -f "%s/ssh_exit" ]] && read -r _ec <"%s/ssh_exit"\nexit "${_ec}"\n' \
    "${_tmp_root}" "${_tmp_root}" "${_tmp_root}" >"${_ssh_bin}/ssh"
chmod +x "${_ssh_bin}/ssh"
export PATH="${_ssh_bin}:${PATH}"

_pass=0
_fail=0

_assert_ok() {
    local _desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        ((_pass++))
    else
        printf "FAIL: %s\n" "${_desc}" >&2
        ((_fail++))
    fi
}

_assert_fail() {
    local _desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        printf "FAIL (expected non-zero): %s\n" "${_desc}" >&2
        ((_fail++))
    else
        ((_pass++))
    fi
}

# Asserts the last two rsync arguments (source, destination) recorded by the mock.
_assert_paths() {
    local _desc="$1" _want_src="$2" _want_dst="$3" _line _prev="" _last=""
    if [[ -f "${_tmp_root}/rsync_args.txt" ]]; then
        while IFS= read -r _line; do
            _prev="${_last}"
            _last="${_line}"
        done <"${_tmp_root}/rsync_args.txt"
    fi
    if [[ "${_prev}" == "${_want_src}" && "${_last}" == "${_want_dst}" ]]; then
        ((_pass++))
    else
        printf "FAIL: %s (got '%s' -> '%s')\n" "${_desc}" "${_prev}" "${_last}" >&2
        ((_fail++))
    fi
}

_reset_mocks() {
    rm -f "${_tmp_root}/rsync_args.txt" "${_tmp_root}/ssh_args.txt" "${_tmp_root}/ssh_exit"
}

# 1. Syntax & basic CLI validation
_assert_ok "rcp syntax" "${_bash_bin}" -n "${_repo_dir}/rcp"
_assert_ok "install.sh syntax" "${_bash_bin}" -n "${_repo_dir}/install.sh"
_assert_fail "rcp no args" "${_repo_dir}/rcp"
_assert_fail "rcp one arg" "${_repo_dir}/rcp" src
_assert_fail "rcp -p missing arg" "${_repo_dir}/rcp" -p
_assert_fail "rcp -p ssh option injection" "${_repo_dir}/rcp" -p "22 -oProxyCommand=id" user@host:a b
_assert_fail "rcp -p port 0" "${_repo_dir}/rcp" -p 0 src dst
_assert_fail "rcp -p port 65536" "${_repo_dir}/rcp" -p 65536 src dst
_assert_fail "rcp -p non-numeric" "${_repo_dir}/rcp" -p abc src dst
# Regression: leading zeros used to crash the octal arithmetic and slip past validation; huge values wrapped around.
for _bad in 08022 00 010 099999 99999 65536 18446744073709551638 123456; do
    _assert_fail "rcp -p rejects ${_bad}" "${_repo_dir}/rcp" -p "${_bad}" src dst
done
_assert_fail "rcp missing rsync" env PATH="/nonexistent" "${_bash_bin}" "${_repo_dir}/rcp" src dst

# Exhaustive invalid single-letter options (51 flags)
for _ch in a b c d e f g h i j k l m n o q r s t u v w x y z A B C D E F G H I J K L M N O P Q R S T U V W X Y Z; do
    _assert_fail "rcp invalid opt -${_ch}" "${_repo_dir}/rcp" "-${_ch}" src dst
done

# 2. Combinatorial remote matrix with mock rsync (10 ports * 5 endpoints * 5 flag sets * 2 checks = 500 assertions)
_mock_bin="${_tmp_root}/mock_bin"
mkdir -p "${_mock_bin}"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"%s/rsync_args.txt"\nexit 0\n' "${_tmp_root}" >"${_mock_bin}/rsync"
chmod +x "${_mock_bin}/rsync"

_ports=(22 8022 2222 2200 443 1024 3000 5000 60000 65535)
_flag_sets=("" "--dry-run" "--delete" "--exclude=*.tmp" "--bwlimit=1000" "--quiet" "--compress")

for _p in "${_ports[@]}"; do
    for _mode in 1 2 3 4 5; do
        case "${_mode}" in
        1)
            _s="user@host:src"
            _d="${_tmp_root}/rem_d1"
            ;;
        2)
            _s="${_tmp_root}/rem_s2"
            _d="user@host:dst"
            mkdir -p "${_s}"
            ;;
        3)
            _s="u0_a275@192.168.1.196:~/storage"
            _d="${_tmp_root}/rem_d3"
            ;;
        4)
            _s="${_tmp_root}/rem_s4"
            _d="backup@10.0.0.5:/srv/bak"
            mkdir -p "${_s}"
            ;;
        5)
            _s="a@b:x"
            _d="c@d:y"
            ;;
        esac
        for _fl in "${_flag_sets[@]}"; do
            _reset_mocks
            if [[ -z "${_fl}" ]]; then
                _assert_ok "rcp -p ${_p} mode=${_mode}" env PATH="${_mock_bin}:${PATH}" "${_repo_dir}/rcp" -p "${_p}" "${_s}" "${_d}"
            else
                _assert_ok "rcp -p ${_p} mode=${_mode} ${_fl}" env PATH="${_mock_bin}:${PATH}" "${_repo_dir}/rcp" -p "${_p}" "${_s}" "${_d}" -- "${_fl}"
            fi
            _assert_ok "verify ssh -p ${_p}" grep -qx "ssh -p ${_p}" "${_tmp_root}/rsync_args.txt"
        done
    done
done

# Mock rsync failure codes (10 exit codes)
for _ec in 1 2 3 5 10 11 12 23 24 255; do
    printf '#!/usr/bin/env bash\nexit %s\n' "${_ec}" >"${_mock_bin}/rsync_fail"
    chmod +x "${_mock_bin}/rsync_fail"
    ln -sf "${_mock_bin}/rsync_fail" "${_mock_bin}/rsync"
    _assert_fail "rcp propagates exit ${_ec}" env PATH="${_mock_bin}:${PATH}" "${_repo_dir}/rcp" "${_tmp_root}/rem_s2" "${_tmp_root}/rem_d1"
done

# 3. Real rsync local directory & file matrix (100+ cases * 3 assertions = 300+ assertions)
_real_src="${_tmp_root}/real_src"
_real_dst="${_tmp_root}/real_dst"
mkdir -p "${_real_src}"

_names=(
    "alpha" "beta" "gamma" "file with spaces" "dot.name" "dash-name"
    "under_score" "12345" "CamelCase" "a.b.c.txt"
)

# 10 names * 4 depths * 2 (dir sync + file sync) = 80 syncs * 4 checks = 320 assertions
for _n in "${_names[@]}"; do
    for _depth in "d1" "d1/d2" "d1/d2/d3" "d 1/d 2"; do
        _cur_s="${_real_src}/${_depth}/${_n}"
        _cur_d="${_real_dst}/${_depth}/${_n}"
        mkdir -p "${_cur_s}"
        printf "data:%s\n" "${_n}" >"${_cur_s}/item.txt"
        printf "skip:%s\n" "${_n}" >"${_cur_s}/item.skip"

        _assert_ok "real dir sync ${_depth}/${_n}" "${_repo_dir}/rcp" "${_cur_s}" "${_cur_d}" -- --exclude='*.skip'
        _assert_ok "real dir synced item.txt" test -f "${_cur_d}/item.txt"
        _assert_fail "real dir excluded item.skip" test -f "${_cur_d}/item.skip"

        _f_dst="${_tmp_root}/files/${_depth}/${_n}_copy.txt"
        _assert_ok "real file sync ${_depth}/${_n}" "${_repo_dir}/rcp" "${_cur_s}/item.txt" "${_f_dst}"
    done
done

# Trailing slash & single-file-to-dir & relative CWD variants (30 assertions)
for _i in 1 2 3 4 5 6 7 8 9 10; do
    _assert_ok "trailing slash dir ${_i}" "${_repo_dir}/rcp" "${_real_src}/d1/alpha/" "${_tmp_root}/slash_${_i}/"
    _assert_ok "file to dir/ ${_i}" "${_repo_dir}/rcp" "${_real_src}/d1/alpha/item.txt" "${_tmp_root}/fdir_${_i}/"
    _assert_ok "file to relative ${_i}" "${_bash_bin}" -c "cd '${_tmp_root}' && '${_repo_dir}/rcp' '${_real_src}/d1/alpha/item.txt' 'rel_${_i}.txt'"
done

# Dry-run & delete & mkdir-blocked (10 assertions)
for _i in 1 2 3; do
    _assert_ok "dry-run ${_i}" "${_repo_dir}/rcp" "${_real_src}/d1/alpha" "${_tmp_root}/dry_${_i}" -- --dry-run
    _assert_fail "dry-run no file ${_i}" test -f "${_tmp_root}/dry_${_i}/item.txt"
done
printf "stale\n" >"${_real_dst}/d1/alpha/stale.txt"
_assert_ok "delete stale" "${_repo_dir}/rcp" "${_real_src}/d1/alpha" "${_real_dst}/d1/alpha" -- --delete
_assert_fail "stale removed" test -f "${_real_dst}/d1/alpha/stale.txt"
printf "blocker\n" >"${_tmp_root}/blocker"
_assert_fail "rcp mkdir blocked by file" "${_repo_dir}/rcp" "${_real_src}/d1/alpha" "${_tmp_root}/blocker/sub"

# Regression: leading-dash filename, local colon path, and root-level single file
printf "dash\n" >"${_tmp_root}/-dashfile.txt"
_assert_ok "rcp leading-dash file" "${_repo_dir}/rcp" "${_tmp_root}/-dashfile.txt" "${_tmp_root}/dash_out/"
_assert_ok "rcp synced leading-dash file" test -f "${_tmp_root}/dash_out/-dashfile.txt"

_assert_ok "rcp local colon path" "${_repo_dir}/rcp" "${_real_src}/d1/alpha" "${_tmp_root}/local:colon"
_assert_ok "rcp local colon synced item.txt" test -f "${_tmp_root}/local:colon/item.txt"

printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"%s/rsync_args.txt"\nexit 0\n' "${_tmp_root}" >"${_mock_bin}/rsync_ok"
chmod +x "${_mock_bin}/rsync_ok"
ln -sf "${_mock_bin}/rsync_ok" "${_mock_bin}/rsync"
_reset_mocks
_assert_ok "rcp root-level single file target" env PATH="${_mock_bin}:${PATH}" "${_repo_dir}/rcp" "${_real_src}/d1/alpha/item.txt" "/out.txt"
_assert_paths "root-level single file paths" "${_real_src}/d1/alpha/item.txt" "/out.txt"

_m() { env PATH="${_mock_bin}:${PATH}" "${_repo_dir}/rcp" "$@"; }

# Regression: 'host:' (remote home) must never become 'host:/' (remote root).
_reset_mocks
_assert_ok "push to host: home" _m "${_real_src}/d1/alpha" root@server: -- --delete
_assert_paths "push to host: maps to home" "${_real_src}/d1/alpha/" "root@server:./"
_reset_mocks
_assert_ok "pull from host: home" _m user@host: "${_tmp_root}/home_pull"
_assert_paths "pull from host: maps to home" "user@host:./" "${_tmp_root}/home_pull/"
_assert_fail "pull from host: skips probe" test -f "${_tmp_root}/ssh_args.txt"
_reset_mocks
_assert_ok "explicit host:/ stays root" _m user@host:/ "${_tmp_root}/root_pull"
_assert_paths "explicit host:/ paths" "user@host:/" "${_tmp_root}/root_pull/"

# Regression: remote single-file pull is detected via one ssh probe; no stray directory.
_reset_mocks
printf "0\n" >"${_tmp_root}/ssh_exit"
_assert_ok "remote file pull" _m -p 2222 "user@host:~/notes.md" "${_tmp_root}/rf/sub/notes.md"
_assert_paths "remote file pull paths" "user@host:~/notes.md" "${_tmp_root}/rf/sub/notes.md"
_assert_ok "remote file pull parent created" test -d "${_tmp_root}/rf/sub"
_assert_fail "remote file pull no stray dir" test -d "${_tmp_root}/rf/sub/notes.md"
_assert_ok "probe uses -p port" grep -qx "2222" "${_tmp_root}/ssh_args.txt"
_assert_ok "probe ends options before host" grep -qx -- "--" "${_tmp_root}/ssh_args.txt"
_assert_ok "probe command" grep -qx "test -f ~/'notes.md'" "${_tmp_root}/ssh_args.txt"

_reset_mocks
printf "0\n" >"${_tmp_root}/ssh_exit"
_assert_ok "remote file with quote and space" _m "user@host:/data/it's a file" "${_tmp_root}/rq.txt"
_assert_ok "probe quotes path for remote shell" grep -qx "test -f '/data/it'\\\\''s a file'" "${_tmp_root}/ssh_args.txt"

_reset_mocks
_assert_ok "remote dir pull" _m "user@host:~/photos" "${_tmp_root}/rd"
_assert_paths "remote dir pull paths" "user@host:~/photos/" "${_tmp_root}/rd/"
_assert_ok "remote dir pull target created" test -d "${_tmp_root}/rd"

_reset_mocks
_assert_ok "remote trailing slash" _m "user@host:~/photos/" "${_tmp_root}/rs"
_assert_fail "remote trailing slash skips probe" test -f "${_tmp_root}/ssh_args.txt"

_reset_mocks
printf "255\n" >"${_tmp_root}/ssh_exit"
_assert_fail "unreachable host fails" _m "user@host:~/photos" "${_tmp_root}/unreach"
_assert_fail "unreachable host no rsync" test -f "${_tmp_root}/rsync_args.txt"
_assert_fail "unreachable host no target dir" test -d "${_tmp_root}/unreach"

# Regression: missing local source fails before creating the target.
_reset_mocks
_assert_fail "missing local source" _m "${_tmp_root}/nope" "${_tmp_root}/nope_out"
_assert_fail "missing local source no target dir" test -d "${_tmp_root}/nope_out"

# Regression: extra positionals without '--' are rejected instead of becoming rsync sources.
_reset_mocks
_assert_fail "extra positional rejected" _m "${_real_src}/d1/alpha" "${_tmp_root}/x1" "${_tmp_root}/x2"
_assert_fail "extra positional no rsync" test -f "${_tmp_root}/rsync_args.txt"
_assert_fail "extra positional no target dir" test -d "${_tmp_root}/x1"
_reset_mocks
_assert_ok "bare -- with no flags" _m "${_real_src}/d1/alpha" "${_tmp_root}/x3" --
_assert_paths "bare -- paths" "${_real_src}/d1/alpha/" "${_tmp_root}/x3/"

# Regression: user flags come after the default -e so a user -e wins in rsync.
_reset_mocks
_assert_ok "user -e passthrough" _m user@host:~/photos/ "${_tmp_root}/ue" -- -e "ssh -i key"
_assert_ok "user -e after default -e" "${_bash_bin}" -c "grep -nx 'ssh -p 8022' '${_tmp_root}/rsync_args.txt' | cut -d: -f1 >'${_tmp_root}/n1'; grep -nx 'ssh -i key' '${_tmp_root}/rsync_args.txt' | cut -d: -f1 >'${_tmp_root}/n2'; ((\$(<'${_tmp_root}/n1') < \$(<'${_tmp_root}/n2')))"

# Regression: relative target starting with '-' (mkdir needs '--').
_reset_mocks
_assert_ok "dash-leading relative target" _m "${_real_src}/d1/alpha" -dashdir
_assert_ok "dash-leading target created" test -d "${_tmp_root}/-dashdir"
_assert_paths "dash-leading target paths" "${_real_src}/d1/alpha/" "-dashdir/"

# 4. install.sh: a mock curl serves files from a fake release directory (404 -> exit 22 when absent)
_release="${_tmp_root}/release"
mkdir -p "${_release}"
if command -v sha256sum >/dev/null 2>&1; then
    _hash=(sha256sum)
else
    _hash=(shasum -a 256)
fi

# Publishes $1 as release/rcp with a matching SHA256SUMS.
_publish() {
    cp "$1" "${_release}/rcp"
    (cd "${_release}" && "${_hash[@]}" rcp >SHA256SUMS)
}
_publish "${_repo_dir}/rcp"

_curl_bin="${_tmp_root}/curl_bin"
mkdir -p "${_curl_bin}"
sed "s|@ROOT@|${_tmp_root}|g" >"${_curl_bin}/curl" <<'EOF'
#!/usr/bin/env bash
_out=""
_url=""
while [[ $# -gt 0 ]]; do
    if [[ "$1" == "-o" ]]; then _out="$2"; shift 2; elif [[ "$1" == http* ]]; then _url="$1"; shift; else shift; fi
done
printf "%s\n" "${_url}" >>"@ROOT@/curl_urls.txt"
[[ -f "@ROOT@/release/${_url##*/}" ]] || exit 22
cp "@ROOT@/release/${_url##*/}" "${_out}"
EOF
chmod +x "${_curl_bin}/curl"

_inst() { env HOME="$1" PATH="${2}:${PATH}" "${_repo_dir}/install.sh"; }
# Asserts install.sh fails AND prints the expected error, so a test cannot pass for the wrong reason.
_assert_inst_err() {
    local _desc="$1" _home="$2" _bin="$3" _msg="$4"
    if _inst "${_home}" "${_bin}" 2>"${_tmp_root}/inst_err" >/dev/null; then
        printf "FAIL (expected non-zero): %s\n" "${_desc}" >&2
        ((_fail++))
    elif grep -qF "${_msg}" "${_tmp_root}/inst_err"; then
        ((_pass++))
    else
        printf "FAIL: %s (stderr: %s)\n" "${_desc}" "$(<"${_tmp_root}/inst_err")" >&2
        ((_fail++))
    fi
}
_no_temp() { ! compgen -G "$1/.local/bin/.rcp.*" >/dev/null; }

for _h_name in "h1" "h2" "home with spaces" "h.dot" "h-dash" "h_under" "h7" "h8" "h9" "h10"; do
    _fh="${_tmp_root}/homes/${_h_name}"
    mkdir -p "${_fh}"
    rm -f "${_tmp_root}/curl_urls.txt"
    _assert_ok "install new ${_h_name}" _inst "${_fh}" "${_curl_bin}"
    _assert_ok "install existing in PATH ${_h_name}" env HOME="${_fh}" PATH="${_fh}/.local/bin:${_curl_bin}:${PATH}" "${_repo_dir}/install.sh"
    _assert_ok "installed rcp +x ${_h_name}" test -x "${_fh}/.local/bin/rcp"
    _assert_ok "installed rcp matches release ${_h_name}" cmp -s "${_repo_dir}/rcp" "${_fh}/.local/bin/rcp"
    _assert_ok "fetched release rcp ${_h_name}" grep -qx "https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest/download/rcp" "${_tmp_root}/curl_urls.txt"
    _assert_ok "fetched release sums ${_h_name}" grep -qx "https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest/download/SHA256SUMS" "${_tmp_root}/curl_urls.txt"
    _assert_ok "no temp files left ${_h_name}" _no_temp "${_fh}"
done

_h1="${_tmp_root}/homes/h1"
cp "${_h1}/.local/bin/rcp" "${_tmp_root}/rcp_before"

_curl_fail_bin="${_tmp_root}/curl_fail_bin"
mkdir -p "${_curl_fail_bin}"
for _ec in 1 6 7 22 28; do
    printf '#!/usr/bin/env bash\nexit %s\n' "${_ec}" >"${_curl_fail_bin}/curl"
    chmod +x "${_curl_fail_bin}/curl"
    _assert_inst_err "install.sh curl exit ${_ec}" "${_h1}" "${_curl_fail_bin}" "Failed to download rcp"
done
_assert_ok "install.sh preserves existing rcp on curl failure" cmp -s "${_tmp_root}/rcp_before" "${_h1}/.local/bin/rcp"

# Release without SHA256SUMS (404)
rm -f "${_release}/SHA256SUMS"
_assert_inst_err "install.sh missing SHA256SUMS" "${_h1}" "${_curl_bin}" "Failed to download SHA256SUMS"
_assert_ok "missing sums no temp" _no_temp "${_h1}"

# Tampered or corrupted download: hash no longer matches
_publish "${_repo_dir}/rcp"
printf "# tampered\n" >>"${_release}/rcp"
_assert_inst_err "install.sh checksum mismatch" "${_h1}" "${_curl_bin}" "Checksum mismatch for rcp"
_assert_ok "checksum mismatch keeps old rcp" cmp -s "${_tmp_root}/rcp_before" "${_h1}/.local/bin/rcp"
_assert_ok "checksum mismatch no temp" _no_temp "${_h1}"

# SHA256SUMS without an rcp entry, or with a malformed hash
_publish "${_repo_dir}/rcp"
printf "%064d  install.sh\n" 0 >"${_release}/SHA256SUMS"
_assert_inst_err "install.sh sums without rcp entry" "${_h1}" "${_curl_bin}" "no valid entry for rcp"
printf "nothex  rcp\n" >"${_release}/SHA256SUMS"
_assert_inst_err "install.sh malformed sums entry" "${_h1}" "${_curl_bin}" "no valid entry for rcp"

# Regression: a 200 response that is not the script (captive portal, proxy page) must not be installed,
# even when the checksum would match.
printf "<html>login</html>\n" >"${_tmp_root}/portal.html"
_publish "${_tmp_root}/portal.html"
_assert_inst_err "install.sh rejects non-script download" "${_h1}" "${_curl_bin}" "not the rcp script"
_assert_ok "install.sh keeps old rcp on bad download" cmp -s "${_tmp_root}/rcp_before" "${_h1}/.local/bin/rcp"
_assert_ok "bad download no temp" _no_temp "${_h1}"

_publish "${_repo_dir}/rcp"

_mock_mv_bin="${_tmp_root}/mock_mv_bin"
mkdir -p "${_mock_mv_bin}"
printf '#!/usr/bin/env bash\nexit 1\n' >"${_mock_mv_bin}/mv"
cp "${_curl_bin}/curl" "${_mock_mv_bin}/curl"
chmod +x "${_mock_mv_bin}/mv" "${_mock_mv_bin}/curl"
_assert_inst_err "install.sh fails when mv fails" "${_h1}" "${_mock_mv_bin}" "Failed to install rcp"
_assert_ok "mv failure no temp" _no_temp "${_h1}"

_mock_chmod_bin="${_tmp_root}/mock_chmod_bin"
mkdir -p "${_mock_chmod_bin}"
printf '#!/usr/bin/env bash\nexit 1\n' >"${_mock_chmod_bin}/chmod"
cp "${_curl_bin}/curl" "${_mock_chmod_bin}/curl"
/bin/chmod +x "${_mock_chmod_bin}/chmod" "${_mock_chmod_bin}/curl"
_assert_inst_err "install.sh chmod failed" "${_h1}" "${_mock_chmod_bin}" "Failed to set permissions"

_assert_inst_err "install.sh mkdir blocked" "${_tmp_root}/blocker" "${_curl_bin}" "Failed to create"

# Hash tool selection: a PATH with only the tools install.sh needs, plus one (or no) hash tool.
_min_bin="${_tmp_root}/min_bin"
mkdir -p "${_min_bin}"
for _tool in bash mkdir rm chmod mv cp; do
    ln -sf "$(command -v "${_tool}")" "${_min_bin}/${_tool}"
done
cp "${_curl_bin}/curl" "${_min_bin}/curl"
_hm="${_tmp_root}/homes/hash_home"
mkdir -p "${_hm}"
_assert_fail "install.sh without any hash tool" env HOME="${_hm}" PATH="${_min_bin}" "${_repo_dir}/install.sh"
_assert_ok "no hash tool message" "${_bash_bin}" -c "env HOME='${_hm}' PATH='${_min_bin}' '${_repo_dir}/install.sh' 2>&1 | grep -q 'sha256sum or shasum is required'"
_assert_fail "no hash tool installs nothing" test -e "${_hm}/.local/bin/rcp"
for _tool in shasum sha256sum; do
    command -v "${_tool}" >/dev/null 2>&1 || continue
    _one_bin="${_tmp_root}/only_${_tool}"
    mkdir -p "${_one_bin}"
    cp -P "${_min_bin}"/* "${_one_bin}/"
    # Wrapper, not a symlink: macOS /usr/bin/shasum is a perl shim that refuses to run from another path.
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$(command -v "${_tool}")" >"${_one_bin}/${_tool}"
    /bin/chmod +x "${_one_bin}/${_tool}"
    rm -f "${_hm}/.local/bin/rcp"
    _assert_ok "install.sh with only ${_tool}" env HOME="${_hm}" PATH="${_one_bin}" "${_repo_dir}/install.sh"
    _assert_ok "install.sh with only ${_tool} matches" cmp -s "${_repo_dir}/rcp" "${_hm}/.local/bin/rcp"
done

# 5. Release notes generator against a throwaway git repository (local only, no global config changes)
_notes="${_repo_dir}/.github/release-notes.sh"
_assert_ok "release-notes.sh syntax" "${_bash_bin}" -n "${_notes}"
_g="${_tmp_root}/notes_repo"
_gc() { git -C "${_g}" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
git init -q "${_g}"
_gc commit -q --allow-empty -m "Initial import"
_gc commit -q --allow-empty -m "feat: first feature"
_gc tag v1.0.0
_gc commit -q --allow-empty -m "feat(cli): add -x flag"
_gc commit -q --allow-empty -m "fix: handle host: as home"
_gc commit -q --allow-empty -m "chore: bump"
_gc tag -a v1.1.0 -m "v1.1.0"
_gc commit -q --allow-empty -m "fix!: breaking fix"
_gc tag v2.0.0

_run_notes() { (cd "${_g}" && GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r "${_notes}" "$@"); }
_run_notes v1.1.0 >"${_tmp_root}/n110.md"
_run_notes v1.0.0 >"${_tmp_root}/n100.md"
_run_notes v2.0.0 >"${_tmp_root}/n200.md"

_assert_ok "notes: features heading" grep -qx "## Features" "${_tmp_root}/n110.md"
_assert_ok "notes: scoped feat stripped" grep -q "^- add -x flag ([0-9a-f]*)$" "${_tmp_root}/n110.md"
_assert_ok "notes: fixes heading" grep -qx "## Fixes" "${_tmp_root}/n110.md"
_assert_ok "notes: fix keeps inner colon" grep -q "^- handle host: as home (" "${_tmp_root}/n110.md"
_assert_ok "notes: other keeps prefix" grep -q "^- chore: bump (" "${_tmp_root}/n110.md"
_assert_fail "notes: excludes previous release" grep -q "first feature" "${_tmp_root}/n110.md"
_assert_ok "notes: compare link (annotated tag)" grep -qxF "**Full changelog:** https://github.com/o/r/compare/v1.0.0...v1.1.0" "${_tmp_root}/n110.md"
_assert_ok "notes: first release has all history" grep -q "^- first feature (" "${_tmp_root}/n100.md"
_assert_ok "notes: first release other" grep -q "^- Initial import (" "${_tmp_root}/n100.md"
_assert_fail "notes: first release no compare link" grep -q "Full changelog" "${_tmp_root}/n100.md"
_assert_ok "notes: breaking fix grouped" grep -q "^- breaking fix (" "${_tmp_root}/n200.md"
_assert_fail "notes: breaking release no features" grep -q "## Features" "${_tmp_root}/n200.md"
_assert_fail "notes: unknown tag" _run_notes v9.9.9
_assert_fail "notes: no tag argument" _run_notes

printf "Tests: %s passed, %s failed\n" "${_pass}" "${_fail}"
[[ ${_fail} -gt 0 ]] && exit 1
exit 0

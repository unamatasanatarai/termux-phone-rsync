# rcp

**Sync files and directories over SSH or locally with one lightweight, Termux-ready command.**

`rcp` wraps `rsync` in a minimal Pure Bash CLI built for fast, repeatable transfers between Android devices (via Termux) and workstations. It ships with resumable progress defaults, automatic directory creation, and zero-boilerplate remote SSH port handling—without hiding `rsync` when you need full control.

[![Latest release](https://img.shields.io/github/v/release/unamatasanatarai/termux-phone-rsync?sort=semver&display_name=tag)](https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest)
![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Bash](https://img.shields.io/badge/language-Bash-4EAA25.svg)

---

## Why rcp

Raw `rsync` commands get repetitive fast when moving files between a workstation and a Termux SSH session: remembering archive and progress flags, specifying non-standard SSH ports like `8022`, creating missing local destination directories beforehand, and getting trailing slashes right for directories versus single files.

`rcp` handles those defaults automatically so everyday transfers take a single short command, while still letting you pass any native `rsync` flag straight through.

---

## Key Capabilities

### Resumable, Progress-Aware Transfers by Default

Every sync runs with `rsync -a --partial --progress`, preserving permissions and timestamps, keeping partial transfers resumable if a connection drops, and showing live progress out of the box.

### Termux-Ready SSH Transport

Remote paths (`user@host:path`) automatically configure `ssh -p 8022` for Termux's default SSH port, with `-p PORT` available whenever you need a different port—for either remote sources or remote destinations.

### Smart Directory & Single-File Handling

Pass a directory and `rcp` normalizes trailing slashes and creates missing local destination directories automatically. Pass a regular file and `rcp` detects it, creates its parent directory if needed, and copies the file cleanly without directory-slash surprises.

For a remote source, `rcp` asks the remote side whether the path is a file with one quick `ssh test -f` call before syncing (skipped when the path ends in `/` or is the bare home `host:`). Without an SSH key you will be prompted for the password twice. A missing local source is an error, so a typo never leaves an empty destination directory behind.

`host:` always means the remote home directory, as in `scp` and `rsync`; only an explicit `host:/` targets the remote root.

### Full Rsync Passthrough

Need `--dry-run`, `--delete`, or `--exclude` patterns? Append `--` followed by any `rsync` flags and `rcp` forwards them directly without restricting what `rsync` can do. Your flags are placed after the defaults, so they win—for example `-- -e "ssh -i ~/.ssh/phone"` replaces the built-in `ssh -p 8022` transport. Any extra argument that is not after `--` is rejected rather than silently treated as another source.

### Minimal-Overhead Pure Bash

Built with Pure Bash parameter expansion and guarded `mkdir` checks to avoid unnecessary subshells and external process forks, with explicit dependency validation and exit-code propagation.

---

## How It Works

```text
1. Provide a source and destination (local path or user@host:path)
2. rcp detects file vs. directory mode and prepares any missing local directories
3. Remote transfers attach ssh -p 8022 (or your -p PORT) automatically
4. rsync executes with -a --partial --progress plus any flags after --
```

---

## Installation

Install the latest release of `rcp` to `~/.local/bin`:

```bash
curl -fsSL https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest/download/install.sh | bash
```

Ensure `~/.local/bin` is in your `PATH` (the installer checks and prints the export line if it is missing).

The installer downloads `rcp` from the latest tagged release (which only exists if the test suite passed in CI), verifies it against the release's `SHA256SUMS` with `sha256sum` or `shasum`, and refuses anything that is not the `rcp` script (for example a captive-portal page). The checksum catches corrupted or truncated downloads; it cannot protect against a compromised GitHub account, because the checksum ships from the same place. Nothing is left behind: the script streams straight into `bash`, and the installer deletes its own temporary download and checksum files on success and on every failure.

To read the installer before running it, stream it into a pager instead (nothing is saved to disk), then run the install command above:

```bash
curl -fsSL https://github.com/unamatasanatarai/termux-phone-rsync/releases/latest/download/install.sh | less
```

---

## Usage

```bash
rcp [-p PORT] <from> <to> [-- RSYNC_ARGS...]
```

### Examples

Pull a folder from Termux over the default port (`8022`):

```bash
rcp u0_a275@192.168.1.196:~/photos ~/backups/photos
```

Use a custom SSH port:

```bash
rcp -p 2222 user@server:/var/data ~/backups/data
```

Preview a sync or mirror with native `rsync` flags:

```bash
rcp ~/docs /mnt/backup/docs -- --dry-run
rcp ~/docs /mnt/backup/docs -- --delete --exclude='*.tmp'
```

Transfer a single file to a remote host or local path:

```bash
rcp ~/notes.md u0_a275@192.168.1.196:~/notes.md
rcp u0_a275@192.168.1.196:~/notes.md ~/backups/notes.md
```

`PORT` must be 1–65535 with no leading zeros.

---

## Testing & Quality

Run the local verification suite:

```bash
./test
```

- **Automated test suite:** 1,132 assertions covering CLI validation, local directory and single-file syncs, spaces in paths, `--` flag passthrough, remote SSH port handling and file probing, exact source/destination arguments passed to `rsync`, error propagation, checksum-verified installation, and release-note generation. Runs under Bash 3.2 and 5.x.
- **Sandboxed:** tests run in a temporary directory with mocked `ssh` first in `PATH`, so they never open a network connection or write into the repository.
- **Formatting:** Formatted with `shfmt -ln bash -i 4 -w`.

---

## Releasing

Push a version tag; GitHub Actions does the rest:

```bash
git tag v1.2.3 && git push origin v1.2.3
```

The [release workflow](.github/workflows/release.yml) rejects tags that are not `vMAJOR.MINOR.PATCH` (optionally `-rc.1` style, published as a pre-release), runs `./test`, builds release notes from commit subjects since the previous tag with [`.github/release-notes.sh`](.github/release-notes.sh) (`feat:` → Features, `fix:` → Fixes, everything else → Other), and publishes `rcp`, `install.sh` and `SHA256SUMS` as release assets. If any test fails, no release is created.

---

## License

This project is licensed under the MIT License — see [LICENSE](LICENSE) for details.

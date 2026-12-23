#!/bin/bash
#
# Copyright (c) 2025 Ronan Le Meillat - SCTG Development
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
# =============================================================================
# Shared age helpers (sourced by the toolkit scripts, never executed)
# =============================================================================
#
# Finds a suitable "age" on this machine, or downloads the official binary, and
# holds the key/recipient rules shared by store, restore and init.
#
# Why age: backups are encrypted to ML-KEM-768 + X25519 hybrid keys, so an
# archive copied today from a git history cannot be decrypted later with a
# quantum computer. age also authenticates the content: a modified file is
# rejected, which AES-CBC could not do.
#
# Sourcing this file only defines variables and functions: it has no side
# effects, so restore can load it even when the backup is in the old format.
# =============================================================================

# Release downloaded when no suitable age is installed. To upgrade, change the
# version AND the six checksums together (GitHub shows them on the release
# page); tests/age.sh then exercises the download.
AGE_VERSION="v1.4.0"
AGE_BASE_URL="https://github.com/FiloSottile/age/releases/download"

# Per-user locations, outside every project: one download and one key serve all
# projects, and neither can be committed by accident.
AGE_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/sensitive_datas/age"
SD_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/sensitive_datas"

# Private key of the current user. AGE_IDENTITY overrides the default path.
SD_DEFAULT_IDENTITY="$SD_CONFIG_DIR/identity.txt"

# Names used inside the project directory (_sensitive_datas_project/). Both are
# meant to be committed: the first is public, the second passphrase-encrypted.
# shellcheck disable=SC2034 # used by the scripts that source this file
SD_RECIPIENTS_NAME="recipients.txt"
# shellcheck disable=SC2034 # same
SD_RECOVERY_NAME="recovery_identity.age"

# Print the platform name used in age release files, e.g. "linux-arm64".
# Args: $1 = output of "uname -s", $2 = output of "uname -m" (parameters rather
# than direct calls so that tests can cover every platform).
# Returns 1 when the platform is not supported.
age_platform() {
    local os arch
    case "$1" in
        Darwin) os=darwin ;;
        Linux)  os=linux ;;                       # includes WSL
        MINGW*|MSYS*|CYGWIN*) os=windows ;;
        *) return 1 ;;
    esac
    case "$2" in
        x86_64|amd64)  arch=amd64 ;;
        aarch64|arm64) arch=arm64 ;;
        *) return 1 ;;
    esac
    # Git Bash is often an emulated x64 program on Windows ARM: "uname -m" then
    # says x86_64, but the kernel name still ends with "-ARM64".
    case "$os:$1" in windows:*ARM64*) arch=arm64 ;; esac
    echo "$os-$arch"
}

# Print the expected SHA-256 of the release archive for a platform.
# The checksums are pinned here, not downloaded: a checksum fetched from the
# same place as the binary would not detect a compromised release.
# Args: $1 = platform from age_platform. Returns 1 when unknown.
age_checksum() {
    case "$1" in
        darwin-amd64)  echo 1e85787809b37cd1917f67029f47f47ee9c9940545beb1f60e08ee5feac3fade ;;
        darwin-arm64)  echo 4df1e454ac5385da12332df159e74c1c834cd59aac80dc084d0dcac3a9ce4876 ;;
        linux-amd64)   echo 63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd ;;
        linux-arm64)   echo 2d6f8a8c3eb30f365103993601a71fce71e57eeccf6a4c43c42192f899eab436 ;;
        windows-amd64) echo 127128b0b996b289f83515cf623665c720260cbfbb3546fbf5954e5f50b7b45f ;;
        windows-arm64) echo 30ba340886f9841ba92b6b53c486356ba80d6f8646894e7397cce73d7b5d22a3 ;;
        *) return 1 ;;
    esac
}

# Tell whether the age found in PATH can do everything the toolkit needs.
# The features are tested instead of the version number because distribution
# builds report versions such as "(devel)". Post-quantum keys need age 1.3+, and
# some packages leave out the plugin used for passphrases.
age_in_path_is_suitable() {
    local help
    command -v age >/dev/null 2>&1 || return 1
    command -v age-plugin-batchpass >/dev/null 2>&1 || return 1
    # Captured first: "| grep -q" could stop the writer early and, under
    # "pipefail", turn a match into a failure.
    help="$(age-keygen -h 2>&1)"
    case "$help" in *-pq*) return 0 ;; *) return 1 ;; esac
}

# Download a URL to a file, with curl or wget (minimal Linux images often have
# only one of them). Args: $1 = URL, $2 = destination file.
age_fetch() {
    if command -v curl >/dev/null 2>&1; then
        # "=https" also applies to redirects: never fall back to plain HTTP.
        curl -fsSL --proto '=https' --connect-timeout 20 --retry 2 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$2" "$1"
    else
        echo "ERROR: curl or wget is required to download age" >&2
        return 1
    fi
}

# Extract a release archive. Args: $1 = archive, $2 = destination directory.
age_extract() {
    case "$1" in
        *.zip)
            if command -v unzip >/dev/null 2>&1; then
                unzip -q "$1" -d "$2"
            else
                # Every supported Windows has PowerShell; it needs Windows paths.
                # They travel in the environment so that quotes in a user name
                # cannot break the command.
                # shellcheck disable=SC2016 # expanded by PowerShell, not by bash
                SD_ZIP="$(cygpath -w "$1")" SD_DEST="$(cygpath -w "$2")" \
                    powershell.exe -NoProfile -Command \
                    'Expand-Archive -LiteralPath $env:SD_ZIP -DestinationPath $env:SD_DEST'
            fi ;;
        *) tar -xzf "$1" -C "$2" ;;
    esac
}

# Download, verify and install the pinned age release into the user cache.
# Args: $1 = platform, $2 = final directory. Returns 1 on any failure, in which
# case nothing is installed.
age_download() {
    local platform="$1" dest="$2" ext=tar.gz archive tmp expected actual
    case "$platform" in windows-*) ext=zip ;; esac
    archive="age-$AGE_VERSION-$platform.$ext"
    expected="$(age_checksum "$platform")" || return 1

    mkdir -p "$(dirname "$dest")" || return 1
    # Same parent as the destination, so that the final "mv" is atomic: an
    # interrupted run never leaves a half-installed age behind.
    tmp="$(mktemp -d "$(dirname "$dest")/tmp.XXXXXX")" || return 1

    echo "age not found (or too old): downloading $archive from github.com/FiloSottile/age"
    if ! age_fetch "$AGE_BASE_URL/$AGE_VERSION/$archive" "$tmp/$archive"; then
        echo "ERROR: download failed: $AGE_BASE_URL/$AGE_VERSION/$archive"
        rm -rf "$tmp"
        return 1
    fi

    # Verified BEFORE extraction: nothing from an unknown archive is used.
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum < "$tmp/$archive" | cut -d' ' -f1)"
    else
        actual="$(shasum -a 256 < "$tmp/$archive" | cut -d' ' -f1)"
    fi
    if [ "$actual" != "$expected" ]; then
        echo "ERROR: checksum mismatch for $archive, the file was NOT used"
        echo "  expected: $expected"
        echo "  actual:   $actual"
        rm -rf "$tmp"
        return 1
    fi

    if ! age_extract "$tmp/$archive" "$tmp" || [ ! -d "$tmp/age" ]; then
        echo "ERROR: cannot extract $archive"
        rm -rf "$tmp"
        return 1
    fi
    # Another run may have installed the same version meanwhile: keep that one.
    [ -d "$dest" ] || mv "$tmp/age" "$dest"
    rm -rf "$tmp"
    echo "✓ age $AGE_VERSION verified and installed in $dest"
}

# Make a suitable age available. Sets AGE_DIR (directory holding the binaries)
# and, for a downloaded copy, puts it first in PATH: age looks up its plugins
# there. Order: PATH, then the user cache, then a download.
# SENSITIVE_DATAS_NO_DOWNLOAD=1 forbids the download (offline or audited hosts).
# Returns 1 with an explanation when age cannot be provided.
ensure_age() {
    local platform
    if age_in_path_is_suitable; then
        AGE_DIR="$(dirname "$(command -v age)")"
        return 0
    fi
    if ! platform="$(age_platform "$(uname -s)" "$(uname -m)")"; then
        echo "ERROR: no age binary for $(uname -s) $(uname -m)."
        echo "Install age 1.3 or later yourself: https://age-encryption.org"
        return 1
    fi
    AGE_DIR="$AGE_CACHE_DIR/$AGE_VERSION/$platform"
    if [ ! -d "$AGE_DIR" ]; then
        if [ "${SENSITIVE_DATAS_NO_DOWNLOAD:-}" = 1 ]; then
            echo "ERROR: age 1.3 or later (with age-plugin-batchpass) is required, and"
            echo "SENSITIVE_DATAS_NO_DOWNLOAD=1 forbids downloading it."
            return 1
        fi
        age_download "$platform" "$AGE_DIR" || return 1
    fi
    PATH="$AGE_DIR:$PATH"
    export PATH
    if ! age_in_path_is_suitable; then
        echo "ERROR: the age binaries in $AGE_DIR do not run on this machine."
        echo "Delete that directory to download them again."
        return 1
    fi
}

# Print the identity (private key) file to use. A relative AGE_IDENTITY is made
# absolute, so call this BEFORE any "cd". The file may not exist.
sd_identity_path() {
    local path="${AGE_IDENTITY:-$SD_DEFAULT_IDENTITY}"
    case "$path" in
        /*|[A-Za-z]:*) echo "$path" ;;            # absolute, Unix or Windows
        *) echo "$PWD/$path" ;;
    esac
}

# Print the public keys of a recipients file, one per line, without comments,
# blank lines or Windows line endings. Args: $1 = file.
sd_list_recipients() {
    tr -d '\r' < "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^#/d' -e '/^$/d'
}

# Refuse a recipients file that is empty or holds a non post-quantum key.
# age itself only refuses a MIX of both kinds: a list made only of classic or
# SSH keys would be accepted and silently lose the post-quantum protection.
# Args: $1 = file. Returns 1 with an explanation when it is not acceptable.
sd_check_recipients() {
    local key count=0
    while IFS= read -r key; do
        count=$((count + 1))
        case "$key" in
            age1pq1*|age1tagpq1*) ;;              # software / hardware hybrid keys
            *)
                printf 'ERROR: not a post-quantum age key in %s: %.24q...\n' "$1" "$key"
                echo "Create one with init_sensitive_keys (classic age1... and SSH keys are refused)."
                return 1 ;;
        esac
    done < <(sd_list_recipients "$1")
    if [ "$count" -eq 0 ]; then
        echo "ERROR: no public key in $1"
        return 1
    fi
}

# Print a short, readable form of each public key (they are 1959 characters
# long). The end is shown because all keys share the same first characters.
# Args: $1 = recipients file.
sd_show_recipients() {
    local key
    while IFS= read -r key; do
        echo "  - ${key:0:16}...${key: -12}"
    done < <(sd_list_recipients "$1")
}

# Tell whether an age file is passphrase-encrypted (its header has a "scrypt"
# stanza) rather than encrypted to keys. Args: $1 = file.
# LC_ALL=C: the bytes after the header are not valid UTF-8 text.
sd_is_passphrase_file() {
    [ "$(LC_ALL=C sed -n '2{s/^\(-> scrypt\) .*/\1/p;q;}' "$1" 2>/dev/null)" = "-> scrypt" ]
}

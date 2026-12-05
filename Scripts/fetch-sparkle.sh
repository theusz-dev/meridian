#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
version=2.10.1
checksum=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
cache="$PWD/.build/sparkle"
distribution="$cache/$version"

if [[ ! -f "$distribution/Sparkle.framework/Sparkle" || ! -x "$distribution/bin/generate_appcast" ]]; then
    mkdir -p "$cache"
    temporary="$(mktemp -d "$cache/.download.XXXXXX")"
    trap 'rm -rf "$temporary"' EXIT
    archive="$temporary/Sparkle.tar.xz"

    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --retry 2 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" \
        --output "$archive"
    digest="$(shasum -a 256 "$archive")"
    if [[ "${digest%% *}" != "$checksum" ]]; then
        printf '%s\n' 'O pacote do Sparkle não corresponde à soma de verificação esperada.' >&2
        exit 1
    fi

    mkdir "$temporary/unpacked"
    tar -xJf "$archive" -C "$temporary/unpacked"
    test -f "$temporary/unpacked/Sparkle.framework/Sparkle"
    test -x "$temporary/unpacked/bin/generate_appcast"
    if ! mv -n "$temporary/unpacked" "$distribution"; then
        test -f "$distribution/Sparkle.framework/Sparkle"
        test -x "$distribution/bin/generate_appcast"
    fi
fi

printf '%s\n' "$distribution"

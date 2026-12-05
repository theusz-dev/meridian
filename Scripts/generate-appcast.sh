#!/bin/bash
set +x
set -euo pipefail

if [[ $# != 3 ]]; then
    printf 'Uso: %s <tag> <arquivo.zip> <appcast.xml>\n' "$0" >&2
    exit 1
fi

tag="$1"
archive="$2"
output="$3"
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ ! -s "$archive" ]]; then
    printf 'Informe uma tag vX.Y.Z e o ZIP do Meridian.\n' >&2
    exit 1
fi

keychain_account="${MERIDIAN_KEYCHAIN_ACCOUNT:-}"
if [[ -z "$keychain_account" ]]; then
    IFS= read -r private_key || true
    if [[ ! "$private_key" =~ ^([A-Za-z0-9+/]{43}=|[A-Za-z0-9+/]{128})$ ]]; then
        printf 'Informe MERIDIAN_KEYCHAIN_ACCOUNT ou forneça a chave privada Sparkle pela entrada padrão.\n' >&2
        exit 1
    fi
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
sparkle="$("$script_dir/fetch-sparkle.sh")"

run_signer() {
    local tool="$1"
    shift
    if [[ -n "$keychain_account" ]]; then
        "$sparkle/bin/$tool" --account "$keychain_account" "$@"
    else
        printf '%s\n' "$private_key" | "$sparkle/bin/$tool" --ed-key-file - "$@"
    fi
}

stage="$(mktemp -d "${TMPDIR:-/tmp}/meridian-appcast.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

archive_name="Meridian-macOS.zip"
staged_archive="$stage/$archive_name"
appcast="$stage/appcast.xml"
release="https://github.com/theusz-dev/meridian/releases"
download_prefix="$release/download/$tag/"
cp "$archive" "$staged_archive"

# Um único ZIP gera um único item. A configuração SURequireSignedFeed do app assina também o XML.
run_signer generate_appcast \
    --maximum-deltas 0 \
    --download-url-prefix "$download_prefix" \
    --link "$release/tag/$tag" \
    -o "$appcast" \
    "$stage"

enclosure="/rss/channel/item/enclosure"
item_count="$(xmllint --nonet --xpath 'count(/rss/channel/item)' "$appcast")"
enclosure_count="$(xmllint --nonet --xpath "count($enclosure)" "$appcast")"
archive_url="$(xmllint --nonet --xpath "string($enclosure/@url)" "$appcast")"
archive_length="$(xmllint --nonet --xpath "string($enclosure/@length)" "$appcast")"
version="$(xmllint --nonet --xpath 'string(/rss/channel/item/*[local-name()="shortVersionString"])' "$appcast")"
signature="$(xmllint --nonet --xpath "string($enclosure/@*[local-name()='edSignature'])" "$appcast")"
if [[ "$item_count" != 1 || "$enclosure_count" != 1 || "$archive_url" != "$download_prefix$archive_name" ||
      "$archive_length" != "$(stat -f '%z' "$staged_archive")" || "$version" != "${tag#v}" ||
      ! "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]]; then
    printf 'O catálogo não contém o ZIP oficial assinado para a tag %s.\n' "$tag" >&2
    exit 1
fi

if ! run_signer sign_update --verify "$appcast" >/dev/null 2>&1 ||
   ! run_signer sign_update --verify "$staged_archive" "$signature" >/dev/null 2>&1; then
    printf 'Falha ao verificar a assinatura Sparkle do catálogo ou do ZIP.\n' >&2
    exit 1
fi

mv "$appcast" "$output"

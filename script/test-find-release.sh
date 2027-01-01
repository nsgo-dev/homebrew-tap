#!/bin/bash
# Tests script/find-release.sh in a copy of the tap, with a gh that answers from files; see README.md.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT INT TERM

fail()
{
  echo "test-find-release: $*" >&2
  exit 1
}

mkdir -p "${work}/bin" "${work}/tap/script" "${work}/tap/Formula"
cp "${root}/script/find-release.sh" "${work}/tap/script/"
cat >"${work}/bin/gh" <<'GH'
#!/bin/bash
# Prints the file named after the last part of the API path asked for.
name=${2##*/}
cat "${FAKE_RELEASES}/${name%%\?*}.json"
GH
chmod 755 "${work}/bin/gh"
export PATH="${work}/bin:${PATH}" FAKE_RELEASES="${work}"

# release TAG [archive to leave out] prints one release as GitHub's API does.
release()
{
  local assets='"checksums.txt"' platform
  for platform in darwin_arm64 darwin_amd64 linux_amd64 linux_arm64
  do
    [[ "${platform}" == "${2:-}" ]] || assets="${assets},\"nsgo_${1#v}_${platform}.tar.gz\""
  done
  jq -n --arg tag "$1" --argjson assets "[${assets}]" \
    '{tag_name: $tag, draft: false, prerelease: ($tag | contains("-")), assets: ($assets | map({name: .}))}'
}

installs()
{
  echo "url \"https://github.com/nsgo-dev/nsgo/releases/download/$2/nsgo_${2#v}_linux_arm64.tar.gz\"" >"${work}/tap/Formula/$1.rb"
}

# finds WANT FORMULA [TAG] checks what find-release.sh prints, an empty WANT being nothing to do.
finds()
{
  local want=$1 got
  shift
  got=$("${work}/tap/script/find-release.sh" "$@" 2>"${work}/stderr") || fail "$*: failed: $(<"${work}/stderr")"
  [[ "${got}" == "${want}" ]] || fail "$*: printed '${got}', not '${want}'"
}

nightly=v0.0.2-nightly.20260101
release v0.0.1 >"${work}/latest.json"
release "${nightly}" >"${work}/${nightly}.json"
jq -s . "${work}/${nightly}.json" "${work}/latest.json" >"${work}/releases.json"

finds v0.0.1 nsgo
finds "${nightly}" nsgo-nightly
installs nsgo v0.0.1
installs nsgo-nightly "${nightly}"
finds "" nsgo
finds "" nsgo-nightly
installs nsgo-nightly v0.0.1
finds "${nightly}" nsgo-nightly "${nightly}"
# A nightly's tag leaves nsgo on its latest release.
finds "" nsgo "${nightly}"

# A release passes the nightlies before it.
release v0.0.2 >"${work}/latest.json"
finds v0.0.2 nsgo-nightly
finds v0.0.2 nsgo

release v0.0.3 linux_arm64 >"${work}/latest.json"
if "${work}/tap/script/find-release.sh" nsgo >"${work}/stdout" 2>"${work}/stderr"
then
  fail "a release lacking an archive was accepted"
fi
grep -q -F "lacks nsgo_0.0.3_linux_arm64.tar.gz" "${work}/stderr" || fail "the error does not name the missing archive"

echo "test-find-release: ok"

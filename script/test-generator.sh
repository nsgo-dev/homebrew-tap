#!/bin/bash
# Tests script/generate-formula.rb against fake releases; see README.md.
#
#   script/test-generator.sh [OUT]
#
# OUT keeps the formula generated for the complete fake release, whose files go to release/ next to OUT, and nsgo-nightly.rb next to it the nightly formula of a fake nightly, whose files go to nightly/.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT INT TERM
out=${1:-${work}/nsgo.rb}
release="$(dirname "${out}")/release"
version=0.0.1
nightly_version=0.0.2-nightly.20260101
nightly_out="$(dirname "${out}")/nsgo-nightly.rb"
nightly_release="$(dirname "${out}")/nightly"

fail()
{
  echo "test-generator: $*" >&2
  exit 1
}

generate()
{
  ruby "${root}/script/generate-formula.rb" "$@"
}

"${root}/script/fake-release.sh" "${release}" "${version}"
generate --base-url "file://${release}" --output "${out}" "v${version}"
for platform in darwin_arm64 darwin_amd64 linux_amd64 linux_arm64
do
  archive="nsgo_${version}_${platform}.tar.gz"
  sum=$(awk -v a="${archive}" '$2 == a { print $1 }' "${release}/checksums.txt")
  url_line="url \"file://${release}/${archive}\""
  # The sha256 line must follow the archive's own url line.
  block=$(grep -A1 -F "${url_line}" "${out}") || fail "the formula lacks ${archive}"
  grep -q -F "sha256 \"${sum}\"" <<<"${block}" || fail "the formula lacks ${archive} with its checksum"
done
grep -q -F "version \"${version}\"" "${out}" || fail "the formula of a release outside GitHub lacks version ${version}"
grep -q -F "class Nsgo < Formula" "${out}" || fail "the formula is not class Nsgo"
grep -q -F 'conflicts_with "nsgo-nightly"' "${out}" || fail "nsgo does not conflict with nsgo-nightly"

"${root}/script/fake-release.sh" "${nightly_release}" "${nightly_version}"
generate --nightly --base-url "file://${nightly_release}" --output "${nightly_out}" "v${nightly_version}"
grep -q -F "class NsgoNightly < Formula" "${nightly_out}" || fail "the nightly formula is not class NsgoNightly"
grep -q -F 'conflicts_with "nsgo"' "${nightly_out}" || fail "nsgo-nightly does not conflict with nsgo"
grep -q -F "url \"file://${nightly_release}/nsgo_${nightly_version}_darwin_arm64.tar.gz\"" "${nightly_out}" ||
  fail "the nightly formula lacks its archive"
# Homebrew misreads a nightly's version from its GitHub URL, so the nightly formula states it there too.
generate --nightly --checksums "${nightly_release}/checksums.txt" --output "${work}/nightly-github.rb" "v${nightly_version}"
grep -q -F "version \"${nightly_version}\"" "${work}/nightly-github.rb" ||
  fail "the nightly formula of a GitHub prerelease lacks version ${nightly_version}"
# A release the nightly formula follows reads its version from its URL, as nsgo's does.
generate --nightly --checksums "${release}/checksums.txt" --output "${work}/nightly-release.rb" "v${version}"
if grep -q "^  version " "${work}/nightly-release.rb"
then
  fail "the nightly formula of a GitHub release states its version"
fi

cp "${out}" "${work}/first.rb"
generate --base-url "file://${release}" --output "${out}" "v${version}"
cmp -s "${work}/first.rb" "${out}" || fail "a second run for the same release changed the formula"

# For a GitHub release Homebrew scans the version from the URL, so the formula must not state it.
generate --checksums "${release}/checksums.txt" --output "${work}/github.rb" "v${version}"
grep -q -F "url \"https://github.com/nsgo-dev/nsgo/releases/download/v${version}/nsgo_${version}_linux_arm64.tar.gz\"" \
  "${work}/github.rb" || fail "the formula of a GitHub release lacks its URL"
if grep -q "^  version " "${work}/github.rb"
then
  fail "the formula of a GitHub release states its version"
fi

refused()
{
  local name=$1
  shift
  local status=0
  ruby "${root}/script/generate-formula.rb" --output "${work}/refused.rb" "$@" 2>"${work}/stderr" || status=$?
  [[ "${status}" -ne 0 ]] || fail "${name}: the generator accepted it"
  [[ ! -e "${work}/refused.rb" ]] || fail "${name}: the generator wrote a formula"
  local message
  message=$(<"${work}/stderr")
  echo "refused ${name}: ${message}"
}

"${root}/script/fake-release.sh" "${work}/partial" "${version}" "nsgo_${version}_linux_arm64.tar.gz"
refused "a release lacking an archive" --base-url "file://${work}/partial" "v${version}"

printf 'not a checksum line\n' >"${work}/malformed.txt"
refused "a malformed checksums.txt" --base-url "file://${release}" --checksums "${work}/malformed.txt" "v${version}"

refused "a tag that is not vX.Y.Z" --base-url "file://${release}" "${version}"
refused "a nightly tag for nsgo" --base-url "file://${nightly_release}" "v${nightly_version}"
refused "a tag that is neither for nsgo-nightly" --nightly --base-url "file://${nightly_release}" "v${nightly_version}-rc"
refused "a missing checksums.txt" --base-url "file://${work}/nowhere" "v${version}"

echo "test-generator: ok"

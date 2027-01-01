#!/bin/bash
# Prints the tag of the nsgo release a formula has yet to install, or nothing when it has none to take; see README.md.
#
#   script/find-release.sh nsgo|nsgo-nightly [TAG]
#
# TAG takes that release instead of the latest. Notices and errors go to stderr as workflow commands.
set -euo pipefail

if [[ "$#" -lt 1 || "$#" -gt 2 ]]
then
  echo "usage: script/find-release.sh nsgo|nsgo-nightly [TAG]" >&2
  exit 2
fi
formula=$1
requested=${2:-}
root=$(cd "$(dirname "$0")/.." && pwd)

stable='^v[0-9]+\.[0-9]+\.[0-9]+$'
nightly='^v[0-9]+\.[0-9]+\.[0-9]+-nightly\.[0-9]{8}$'
# A requested tag is for the formula whose form it has; the other formula follows its latest.
if [[ "${formula}" == nsgo && "${requested}" =~ ${nightly} ]] || [[ "${formula}" == nsgo-nightly && -n "${requested}" && ! "${requested}" =~ ${nightly} ]]
then
  requested=""
fi
if [[ -n "${requested}" ]]
then
  release=$(gh api "repos/nsgo-dev/nsgo/releases/tags/${requested}")
else
  release=$(gh api repos/nsgo-dev/nsgo/releases/latest)
  if [[ "${formula}" == nsgo-nightly ]]
  then
    # The newest nightly prerelease, unless a release has since passed it: nightlies are named X.Y.(Z+1)-nightly after the release X.Y.Z they follow.
    latest=$(jq -r .tag_name <<<"${release}")
    night=$(gh api "repos/nsgo-dev/nsgo/releases?per_page=50" | jq -c --arg re "${nightly}" '[.[] | select(.prerelease and (.draft | not) and (.tag_name | test($re)))] | first // empty')
    if [[ -n "${night}" ]]
    then
      base=$(jq -r .tag_name <<<"${night}" | sed 's/-nightly.*//')
      newest=$(printf '%s\n%s\n' "${latest}" "${base}" | sort -V | tail -n 1)
      if [[ "${base}" == "${newest}" && "${base}" != "${latest}" ]]
      then
        release=${night}
      fi
    fi
  fi
fi
tag=$(jq -r .tag_name <<<"${release}")
if [[ ! "${tag}" =~ ${stable} ]] && [[ "${formula}" == nsgo || ! "${tag}" =~ ${nightly} ]]
then
  echo "::error::release ${tag} is not a tag ${formula} takes" >&2
  exit 1
fi
version=${tag#v}

current=""
if [[ -f "${root}/Formula/${formula}.rb" ]]
then
  current=$(sed -n 's|.*/releases/download/\(v[^/]*\)/.*|\1|p' "${root}/Formula/${formula}.rb" | sort -u)
fi
if [[ "${current}" == "${tag}" ]]
then
  echo "::notice::Formula/${formula}.rb already installs ${tag}" >&2
  exit 0
fi

assets=$(jq -r '.assets[].name' <<<"${release}")
if ! grep -qx checksums.txt <<<"${assets}"
then
  # Releases before v0.3.4 carry no binaries; a scheduled run waits for one that does.
  if [[ -n "${requested}" ]]
  then
    echo "::error::release ${tag} has no checksums.txt" >&2
    exit 1
  fi
  echo "::notice::release ${tag} has no checksums.txt, so no binaries for the formula yet" >&2
  exit 0
fi
missing=""
for platform in darwin_arm64 darwin_amd64 linux_amd64 linux_arm64
do
  archive="nsgo_${version}_${platform}.tar.gz"
  grep -qxF "${archive}" <<<"${assets}" || missing="${missing} ${archive}"
done
if [[ -n "${missing}" ]]
then
  echo "::error::release ${tag} lacks${missing}" >&2
  exit 1
fi
echo "${tag}"

#!/usr/bin/env bash
# Tests this repo with the newest code of the dox repo, not with pub.dev.
# It clones dox next to this repo (a folder that is there is kept) and writes
# pubspec_overrides.yaml. On a release tag it does nothing: a release tests on
# pub.dev only. DOX_DIR: another clone. DOX_REF: another branch.
set -euo pipefail

if [ "${GITHUB_REF_TYPE:-}" = tag ]; then
  echo "tag $GITHUB_REF_NAME: the Dox packages come from pub.dev"
  exit 0
fi
root=$(cd "$(dirname "$0")/.." && pwd)
dir=${DOX_DIR:-$(cd "$root/.." && pwd)/dox}
[ -d "$dir" ] || git clone -q --depth 1 --branch "${DOX_REF:-v3.4}" https://github.com/dartondox/dox.git "$dir"
{
  echo "# written by ci/use-siblings.sh"
  echo "dependency_overrides:"
  for p in annotation builder cache convert core http-server io; do
    printf '  dox_%s:\n    path: %s/packages/dox-%s\n' "${p//-/_}" "$dir" "$p"
  done
} > "$root/pubspec_overrides.yaml"
cat "$root/pubspec_overrides.yaml"

#!/usr/bin/env bash
# Compares the last curl version handled in this fork with the latest stable
# curl release tag of https://github.com/curl/curl and prints a RESULT line.
#
# A curl version is "handled" when the fork has a branch for it, named
# my_curl-<major>_<minor>_<patch> with an optional _<revision>, for example
# my_curl-8_22_0 and my_curl-8_22_0_1.
#
# Exit code: 0 when the comparison was made (new version or not), 2 on error.
# Needs only git, grep, sed, sort and awk; curl is used as a fallback source.

set -u

CURL_REPO_URL="https://github.com/curl/curl"
FORK_REMOTE="origin"
# Leaves out branches such as my_curl-8_18_0_temp.
HANDLED_BRANCH_PATTERN='^my_curl-[0-9]+_[0-9]+_[0-9]+(_[0-9]+)?$'
# Stable release tags look like curl-8_23_0. This pattern leaves out the release
# candidates (rc-8_24_0-1), the old pre-releases (curl-7_9_7-pre2) and tiny-curl.
STABLE_TAG_PATTERN='^curl-[0-9]+_[0-9]+(_[0-9]+)?$'

fail() {
    echo "RESULT: ERROR: $1"
    exit 2
}

# Prints the highest of the dotted versions read from stdin. The fourth
# component, when present, is the revision of a handled branch.
highest_version() {
    sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -n 1
}

# Prints the version padded or cut to exactly three components: 8.22.0.1 -> 8.22.0
three_components() {
    echo "$1" | awk -F. '{ printf "%d.%d.%d\n", $1, $2, $3 }'
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(git -C "$script_dir" rev-parse --show-toplevel 2>/dev/null)" \
    || fail "the script is not inside a git repository"

# --- 1. The last curl version handled in the fork ---------------------------
# The branches known locally (local branches and remote-tracking ones) ...
local_branches="$(git -C "$repo_root" for-each-ref --format='%(refname)' refs/heads refs/remotes \
    | sed -E -e 's#^refs/heads/##' -e 's#^refs/remotes/[^/]+/##')"

# ... plus the branches the fork has right now. A cloud checkout may hold a
# single branch, and a local clone may not have fetched lately.
remote_branches="$(GIT_TERMINAL_PROMPT=0 git -C "$repo_root" ls-remote --heads "$FORK_REMOTE" 2>/dev/null \
    | sed 's#.*refs/heads/##')"
[ -n "$remote_branches" ] \
    || echo "note: the branches of '$FORK_REMOTE' could not be listed, only the locally known branches are used"

handled_branches="$(printf '%s\n%s\n' "$local_branches" "$remote_branches" \
    | grep -E "$HANDLED_BRANCH_PATTERN" | sort -u)"

[ -n "$handled_branches" ] || fail "no branch like my_curl-8_22_0_1 found in $repo_root or on '$FORK_REMOTE'"

handled_highest="$(echo "$handled_branches" | sed -e 's/^my_curl-//' -e 's/_/./g' | highest_version)"
handled_branch="my_curl-$(echo "$handled_highest" | sed 's/\./_/g')"
handled_curl_version="$(three_components "$handled_highest")"

# --- 2. The latest stable curl release tag ----------------------------------
tags="$(git ls-remote --tags --refs "$CURL_REPO_URL" 2>/dev/null | sed 's#.*refs/tags/##')"
source_used="tag list of $CURL_REPO_URL"

if [ -z "$tags" ]; then
    # The tag list is not reachable (for example a sandbox that only allows git
    # access to its own repositories). GitHub's "latest release" link redirects
    # to the newest release that is not a pre-release.
    latest_url="$(curl -fsSL -o /dev/null -w '%{url_effective}' "$CURL_REPO_URL/releases/latest" 2>/dev/null)"
    tags="${latest_url##*/}"
    source_used="latest release link of $CURL_REPO_URL"
fi

latest_curl_version="$(echo "$tags" | grep -E "$STABLE_TAG_PATTERN" \
    | sed -e 's/^curl-//' -e 's/_/./g' | highest_version)"

[ -n "$latest_curl_version" ] || fail "could not read the curl release tags from $CURL_REPO_URL"

latest_tag="curl-$(echo "$latest_curl_version" | sed 's/\./_/g')"
latest_curl_version="$(three_components "$latest_curl_version")"

echo "handled curl branches : $(echo "$handled_branches" | wc -l | tr -d ' ') found, the highest is $handled_branch"
echo "last handled curl     : $handled_curl_version"
echo "latest stable curl    : $latest_curl_version  (tag $latest_tag, from the $source_used)"

# --- 3. Compare --------------------------------------------------------------
newest="$(printf '%s\n%s\n' "$handled_curl_version" "$latest_curl_version" | highest_version)"

if [ "$handled_curl_version" != "$latest_curl_version" ] && [ "$newest" = "$latest_curl_version" ]; then
    echo "RESULT: NEW VERSION AVAILABLE: curl $latest_curl_version (the last handled version is $handled_curl_version, branch $handled_branch)"
else
    echo "RESULT: NO NEW VERSION: the last handled curl is $handled_curl_version (branch $handled_branch), the latest stable release is $latest_curl_version"
fi

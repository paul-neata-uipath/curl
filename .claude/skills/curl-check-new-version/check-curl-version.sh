#!/usr/bin/env bash
# Compares the last curl version handled in this fork with the latest stable
# curl release tag of https://github.com/curl/curl, and reports how far the
# work on the handled version is. Prints a STATUS line and a RESULT line, and,
# when there is a new version, NEXT lines with the skills to run for it.
#
# A curl version is "handled" when the fork has a version branch for it, named
# my_curl-<major>_<minor>_<patch>, for example my_curl-8_22_0. The version
# branch starts at the commit of the official release tag (curl-8_22_0). The
# work itself is done on a revision branch, my_curl-8_22_0_1, which is merged
# into the version branch through a pull request. So the development of a
# version is finished once its version branch is no longer at the release tag,
# and it is in progress while a revision branch exists and is not merged.
#
# Exit code: 0 when the comparison was made (new version or not), 2 on error.
# Needs only git, grep, sed, sort and awk. gh is used when it is installed and
# logged in (it knows the state of a pull request), and curl as a fallback
# source of the release tags.

set -u

CURL_REPO_URL="https://github.com/curl/curl"
FORK_REMOTE="origin"
# The branch of the fork that has the skills.
SKILLS_BRANCH="uipath_skills"
# Leaves out the revision branches (my_curl-8_22_0_1) and branches such as
# my_curl-8_18_0_temp.
VERSION_BRANCH_PATTERN='^my_curl-[0-9]+_[0-9]+_[0-9]+$'
# Stable release tags look like curl-8_23_0. This pattern leaves out the release
# candidates (rc-8_24_0-1), the old pre-releases (curl-7_9_7-pre2) and tiny-curl.
STABLE_TAG_PATTERN='^curl-[0-9]+_[0-9]+(_[0-9]+)?$'

fail() {
    echo "RESULT: ERROR: $1"
    exit 2
}

# Prints the highest of the dotted versions read from stdin.
highest_version() {
    sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1
}

# Prints the version padded to exactly three components: 7.10 -> 7.10.0
three_components() {
    echo "$1" | awk -F. '{ printf "%d.%d.%d\n", $1, $2, $3 }'
}

# Finds the newest pull request merged into a branch of the fork, and prints
# "<number> MERGED". Prints nothing when there is none or gh is not usable:
# only gh knows the branch a pull request was merged into.
find_merged_pull_request() {
    local number

    command -v gh >/dev/null 2>&1 || return 0
    number="$(gh pr list --repo "$fork_slug" --base "$1" --state merged --limit 100 \
        --json number --jq '.[].number' 2>/dev/null | sort -n | tail -n 1)"
    [ -z "$number" ] || echo "$number MERGED"
}

# Finds the pull request made from a branch of the fork. Prints
# "<number> <state>", where the state is MERGED, OPEN or CLOSED, or is missing
# when it is not known. Prints nothing when the branch has no pull request.
# Returns 1 when the pull requests could not be checked at all.
find_pull_request() {
    local branch="$1" prs pull_refs branch_sha

    # gh finds the pull requests by their head branch, and knows their state.
    if command -v gh >/dev/null 2>&1 \
        && prs="$(gh pr list --repo "$fork_slug" --head "$branch" --state all --limit 100 \
            --json number,state --jq '.[] | "\(.number) \(.state)"' 2>/dev/null)"; then
        [ -n "$prs" ] || return 0
        # A merged pull request wins over an open one, and that over a closed one.
        echo "$prs" \
            | awk '{ rank = ($2 == "MERGED") ? 3 : ($2 == "OPEN") ? 2 : 1; print rank, $1, $2 }' \
            | sort -k1,1n -k2,2n | tail -n 1 | cut -d' ' -f2-
        return 0
    fi

    # Without gh: GitHub keeps the head of pull request N in refs/pull/N/head,
    # so a pull request made from the branch points at the same commit as it.
    pull_refs="$(echo "$remote_refs" | grep 'refs/pull/')"
    [ -n "$pull_refs" ] || return 1
    branch_sha="$(echo "$remote_refs" | awk -v ref="refs/heads/$branch" '$2 == ref { print $1 }')"
    [ -n "$branch_sha" ] || return 0
    echo "$pull_refs" \
        | awk -v sha="$branch_sha" '$1 == sha { split($2, part, "/"); print part[3] }' \
        | sort -n | tail -n 1
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(git -C "$script_dir" rev-parse --show-toplevel 2>/dev/null)" \
    || fail "the script is not inside a git repository"

# --- 1. The last curl version handled in the fork ---------------------------
# The branches known locally (local branches and remote-tracking ones) ...
local_branches="$(git -C "$repo_root" for-each-ref --format='%(refname)' refs/heads refs/remotes \
    | sed -E -e 's#^refs/heads/##' -e 's#^refs/remotes/[^/]+/##')"

# ... plus the branches the fork has right now. A cloud checkout may hold a
# single branch, and a local clone may not have fetched lately. The heads of
# the fork's pull requests come in the same call, for find_pull_request.
remote_refs="$(GIT_TERMINAL_PROMPT=0 git -C "$repo_root" ls-remote "$FORK_REMOTE" \
    'refs/heads/*' 'refs/pull/*/head' 2>/dev/null)"
remote_branches="$(echo "$remote_refs" | sed -n 's#^.*refs/heads/##p')"
[ -n "$remote_branches" ] \
    || echo "note: the branches of '$FORK_REMOTE' could not be listed, only the locally known branches are used"

all_branches="$(printf '%s\n%s\n' "$local_branches" "$remote_branches" | sort -u)"
version_branches="$(echo "$all_branches" | grep -E "$VERSION_BRANCH_PATTERN")"

[ -n "$version_branches" ] || fail "no branch like my_curl-8_22_0 found in $repo_root or on '$FORK_REMOTE'"

handled_curl_version="$(echo "$version_branches" | sed -e 's/^my_curl-//' -e 's/_/./g' | highest_version)"
handled_branch="my_curl-$(echo "$handled_curl_version" | sed 's/\./_/g')"

# --- 2. The latest stable curl release tag ----------------------------------
# The list has two lines for an annotated tag: the tag itself and, with ^{}
# after its name, the commit it points at. STABLE_TAG_PATTERN drops the latter.
tag_refs="$(git ls-remote --tags "$CURL_REPO_URL" 2>/dev/null)"
tags="$(echo "$tag_refs" | sed -n 's#^.*refs/tags/##p')"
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

echo "handled curl branches : $(echo "$version_branches" | wc -l | tr -d ' ') found, the highest is $handled_branch"
echo "last handled curl     : $handled_curl_version"
echo "latest stable curl    : $latest_curl_version  (tag $latest_tag, from the $source_used)"

# --- 3. How far the work on the handled version is ---------------------------
# The fork's page on GitHub, from a remote url such as
# git@github.com:owner/repo.git, https://github.com/owner/repo or the
# http://.../git/owner/repo of a cloud checkout.
fork_slug="$(git -C "$repo_root" remote get-url "$FORK_REMOTE" 2>/dev/null \
    | sed -E -e 's#/+$##' -e 's#\.git$##' -e 's#^.*[/:]([^/:]+/[^/:]+)$#\1#')"
fork_web_url="https://github.com/$fork_slug"

# Is anything merged into the version branch? It starts at the commit of the
# release tag, so it has something merged once it is at another commit.
handled_tag="curl-$(echo "$handled_curl_version" | sed 's/\./_/g')"
tag_commit="$(echo "$tag_refs" | awk -v tag="refs/tags/$handled_tag" '
    $2 == tag "^{}" { commit = $1 }
    $2 == tag       { plain = $1 }
    END             { print (commit != "") ? commit : plain }')"
branch_commit="$(echo "$remote_refs" | awk -v ref="refs/heads/$handled_branch" '$2 == ref { print $1 }')"
[ -n "$branch_commit" ] || branch_commit="$(git -C "$repo_root" rev-parse -q --verify "refs/remotes/$FORK_REMOTE/$handled_branch" 2>/dev/null \
    || git -C "$repo_root" rev-parse -q --verify "refs/heads/$handled_branch" 2>/dev/null)"

if [ -z "$tag_commit" ] || [ -z "$branch_commit" ]; then
    merged="unknown"
elif [ "$branch_commit" = "$tag_commit" ]; then
    merged="no"
else
    merged="yes"
fi

# The revision branch of the handled version; the highest one if there are more.
revision_branch="$(echo "$all_branches" | grep -E "^${handled_branch}_[0-9]+$" \
    | sort -t_ -k5,5n | tail -n 1)"

if [ -n "$remote_branches" ] && ! echo "$remote_branches" | grep -qxF "$revision_branch"; then
    branch_link="it is only in the local clone, not pushed to '$FORK_REMOTE'"
else
    branch_link="$fork_web_url/tree/$revision_branch"
fi

# The pull request to show: the one merged into the version branch, or else
# the one made from the revision branch.
pull_request=""
pull_requests_checked="yes"
[ "$merged" = "no" ] || pull_request="$(find_merged_pull_request "$handled_branch")"
if [ -z "$pull_request" ] && [ -n "$revision_branch" ]; then
    pull_request="$(find_pull_request "$revision_branch")" || pull_requests_checked="no"
fi

pr_number=""
pr_state=""
[ -z "$pull_request" ] || read -r pr_number pr_state <<< "$pull_request"
pr_merged="no"
[ "$pr_state" != "MERGED" ] || pr_merged="yes"
case "$pr_state" in
    MERGED) pr_state=" (merged)" ;;
    OPEN)   pr_state=" (open)" ;;
    CLOSED) pr_state=" (closed without merging)" ;;
    *)      pr_state="" ;;
esac
pr_link="pull request #$pr_number$pr_state: $fork_web_url/pull/$pr_number"

# Finished means merged. A revision branch that is not merged into the version
# branch is work in progress, with or without a pull request.
if [ "$merged" = "yes" ] && [ -n "$pr_number" ]; then
    status="DEVELOPMENT FINISHED: branch $handled_branch has changes merged on top of $handled_tag, $pr_link"
elif [ "$merged" = "yes" ]; then
    status="DEVELOPMENT FINISHED: branch $handled_branch has changes merged on top of $handled_tag, their pull request was not found"
elif [ "$merged" = "unknown" ] && [ "$pr_merged" = "yes" ]; then
    status="DEVELOPMENT FINISHED: branch $revision_branch has $pr_link"
elif [ "$merged" = "unknown" ] && [ -n "$pr_number" ]; then
    status="UNKNOWN: branch $handled_branch could not be compared with the release tag $handled_tag, branch $revision_branch has $pr_link"
elif [ "$merged" = "unknown" ] && [ -n "$revision_branch" ]; then
    status="UNKNOWN: branch $handled_branch could not be compared with the release tag $handled_tag, the revision branch is $revision_branch: $branch_link"
elif [ "$merged" = "unknown" ]; then
    status="UNKNOWN: branch $handled_branch could not be compared with the release tag $handled_tag"
elif [ -z "$revision_branch" ]; then
    status="DEVELOPMENT STARTED: branch $handled_branch is still at $handled_tag, nothing is merged into it"
elif [ -n "$pr_number" ]; then
    status="DEVELOPMENT IN PROGRESS: branch $revision_branch is not merged into $handled_branch yet, $pr_link"
elif [ "$pull_requests_checked" = "no" ]; then
    status="DEVELOPMENT IN PROGRESS: branch $revision_branch is not merged into $handled_branch yet, its pull requests could not be checked: $branch_link"
else
    status="DEVELOPMENT IN PROGRESS: branch $revision_branch is not merged into $handled_branch yet and has no pull request: $branch_link"
fi

echo "STATUS: curl $handled_curl_version: $status"

# --- 4. Compare --------------------------------------------------------------
newest="$(printf '%s\n%s\n' "$handled_curl_version" "$latest_curl_version" | highest_version)"

if [ "$handled_curl_version" != "$latest_curl_version" ] && [ "$newest" = "$latest_curl_version" ]; then
    # What to run next, and the repository each skill is in. The letters are the
    # ones of the last section of the pull request description (A is this check).
    echo "NEXT: to build curl $latest_curl_version for UiPath, run these skills, in this order:"
    echo "NEXT: B) /curl-build-new-version - builds the new version (steps 1 to 11 of the recipe) and opens the pull request. Repository: $fork_web_url, branch $SKILLS_BRANCH. Runs on Windows only."
    echo "NEXT: C) /curl-verify <link of the pull request opened by B> - reviews that pull request and posts the result as a comment on it. Repository: $fork_web_url, branch $SKILLS_BRANCH. Runs on Windows."
    echo "NEXT: D) /curl-update-in-driver <link of the pull request opened by B> - publishes the curl package to the UiPath-Internal feed if it is not there (step 12 of the recipe) and opens a draft pull request in Driver for each branch the user chooses (step 13). Not in a repository: a folder on Paul Neata's local machine. Runs on Windows."
    echo "RESULT: NEW VERSION AVAILABLE: curl $latest_curl_version (the last handled version is $handled_curl_version, branch $handled_branch)"
else
    echo "RESULT: NO NEW VERSION: the last handled curl is $handled_curl_version (branch $handled_branch), the latest stable release is $latest_curl_version"
fi

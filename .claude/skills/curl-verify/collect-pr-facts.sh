#!/usr/bin/env bash
# Collects what a reviewer checks on a pull request of a UiPath curl build, for
# the first two parts of /curl-verify:
#
#   1. the changed files, each compared with the previous pull request
#   2. the title and the commits
#
# Usage: collect-pr-facts.sh https://github.com/paul-neata-uipath/curl/pull/9
#
# "The previous pull request" is the one merged before this one: into the same
# version branch if there is one, otherwise into the branch of the previous
# curl version. The UiPath changes of a pull request are the difference between
# the official release tag and its head, so the two pull requests are compared
# change against change, with their version numbers masked.
#
# Output: a FILE block for each changed file and a line for each check, with
# OK, WARN or ERROR in front, DIFF blocks where something differs, a
# SECTION 1 and a SECTION 2 line with the worst status of the part, and a final
# line that starts with RESULT:.
#
# It fetches the two pull request heads and the release tags into the local
# clone, and changes nothing else. Needs git and a logged in gh.
# Exit code: 0 when the facts were collected (whatever the statuses), 2 on error.

set -u

# How far a change may move, in lines, and still be "at about the same line".
LINE_TOLERANCE=20
# How many lines of a difference are printed.
DIFF_LIMIT=120
FORK_REMOTE="origin"

fail() {
    echo "RESULT: ERROR: $1"
    exit 2
}

# --- Statuses -----------------------------------------------------------------
file_status="OK"
section_status="OK"

worse() {
    case "$1$2" in
        *ERROR*) echo "ERROR" ;;
        *WARN*)  echo "WARN" ;;
        *)       echo "OK" ;;
    esac
}

check() {
    echo "  $1: $2"
    file_status="$(worse "$file_status" "$1")"
    section_status="$(worse "$section_status" "$1")"
}

begin_file() {
    echo
    echo "FILE: $1"
    file_status="OK"
}

end_file() {
    echo "  STATUS: $file_status"
}

# Prints a difference, indented, up to DIFF_LIMIT lines.
print_diff() {
    local text="$1" count
    count="$(echo "$text" | wc -l | tr -d ' ')"
    echo "  DIFF (previous pull request -> this one, version numbers masked):"
    echo "$text" | head -n "$DIFF_LIMIT" | sed 's/^/  | /'
    [ "$count" -le "$DIFF_LIMIT" ] || echo "  | ... ($((count - DIFF_LIMIT)) more lines)"
}

# --- The pull request ---------------------------------------------------------
[ $# -eq 1 ] || fail "exactly one argument is needed: the link of the pull request, like https://github.com/paul-neata-uipath/curl/pull/9"

if [[ "$1" =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)(/.*)?$ ]]; then
    slug="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
    number="${BASH_REMATCH[3]}"
else
    fail "'$1' is not a pull request link like https://github.com/paul-neata-uipath/curl/pull/9"
fi
[ "$slug" != "curl/curl" ] || fail "this is a pull request of the official curl, not of the UiPath fork"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(git -C "$script_dir" rev-parse --show-toplevel 2>/dev/null)" \
    || fail "the script is not inside a git repository"
git_() { git -C "$repo_root" "$@"; }

fork_slug="$(git_ remote get-url "$FORK_REMOTE" 2>/dev/null \
    | sed -E -e 's#/+$##' -e 's#\.git$##' -e 's#^.*[/:]([^/:]+/[^/:]+)$#\1#')"
[ "$fork_slug" = "$slug" ] || fail "the pull request is of $slug, but the '$FORK_REMOTE' remote of this clone is $fork_slug"

command -v gh >/dev/null 2>&1 || fail "gh is not installed"

# Prints: number, state, head branch, head commit, base branch, link, title (tab separated).
pr_fields() {
    gh pr view "$1" --repo "$slug" --json number,state,headRefName,headRefOid,baseRefName,url,title \
        --jq '[.number, .state, .headRefName, .headRefOid, .baseRefName, .url, .title] | @tsv' 2>/dev/null
}

IFS=$'\t' read -r pr_number pr_state pr_head pr_sha pr_base pr_url pr_title <<< "$(pr_fields "$number")"
[ -n "${pr_sha:-}" ] || fail "the pull request $number of $slug could not be read with gh"

[[ "$pr_base" =~ ^my_curl-([0-9]+)_([0-9]+)_([0-9]+)$ ]] \
    || fail "the pull request is not into a version branch like my_curl-8_22_0, but into $pr_base"
version="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
[[ "$pr_head" =~ ^${pr_base}_([1-9][0-9]*)$ ]] \
    || fail "the pull request is not from a revision branch like ${pr_base}_1, but from $pr_head"
revision="${BASH_REMATCH[1]}"
package="$version.$revision"
tag="curl-${version//./_}"

# --- The previous pull request ------------------------------------------------
# The newest merged pull request with a lower number into the given branch.
merged_before() {
    gh pr list --repo "$slug" --base "$1" --state merged --limit 100 --json number \
        --jq '.[].number' 2>/dev/null | awk -v max="$number" '$1 < max' | sort -n | tail -n 1
}

previous_number="$(merged_before "$pr_base")"
if [ -z "$previous_number" ]; then
    previous_branch="$(GIT_TERMINAL_PROMPT=0 git_ ls-remote --heads "$FORK_REMOTE" 'my_curl-*' 2>/dev/null \
        | sed 's#.*refs/heads/##' | grep -E '^my_curl-[0-9]+_[0-9]+_[0-9]+$' \
        | sed -e 's/^my_curl-//' -e 's/_/./g' \
        | awk -F. -v v="$version" 'BEGIN { split(v, c, ".") }
            $1 < c[1] || ($1 == c[1] && $2 < c[2]) || ($1 == c[1] && $2 == c[2] && $3 < c[3])' \
        | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1 | sed -e 's/\./_/g' -e 's/^/my_curl-/')"
    [ -n "$previous_branch" ] || fail "no branch of a curl version before $version was found on '$FORK_REMOTE'"
    previous_number="$(merged_before "$previous_branch")"
    [ -n "$previous_number" ] || fail "no merged pull request into $previous_branch was found"
fi

IFS=$'\t' read -r prev_number prev_state prev_head prev_sha prev_base prev_url prev_title <<< "$(pr_fields "$previous_number")"
[ -n "${prev_sha:-}" ] || fail "the previous pull request $previous_number could not be read with gh"

[[ "$prev_base" =~ ^my_curl-([0-9]+)_([0-9]+)_([0-9]+)$ ]] \
    || fail "the previous pull request $prev_number is not into a version branch, but into $prev_base"
prev_version="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.${BASH_REMATCH[3]}"
prev_tag="curl-${prev_version//./_}"
# The branches of the oldest pull requests have other names, with no revision.
prev_package="$prev_version"
if [[ "$prev_head" =~ ^${prev_base}_([1-9][0-9]*)$ ]]; then
    prev_package="$prev_version.${BASH_REMATCH[1]}"
fi

# --- The commits, fetched into the local clone ----------------------------------
git_ fetch -q --no-tags "$FORK_REMOTE" "refs/pull/$pr_number/head" "refs/pull/$prev_number/head" 2>/dev/null
git_ cat-file -e "$pr_sha^{commit}" 2>/dev/null || fail "the head commit $pr_sha of the pull request could not be fetched"
git_ cat-file -e "$prev_sha^{commit}" 2>/dev/null || fail "the head commit $prev_sha of the previous pull request could not be fetched"

# Prints the commit of a release tag, fetching the tag if the clone lacks it.
tag_commit() {
    git_ rev-parse -q --verify "refs/tags/$1^{commit}" 2>/dev/null && return 0
    git_ fetch -q --no-tags "$FORK_REMOTE" tag "$1" 2>/dev/null \
        || git_ fetch -q --no-tags https://github.com/curl/curl tag "$1" 2>/dev/null
    git_ rev-parse -q --verify "refs/tags/$1^{commit}" 2>/dev/null
}

tag_sha="$(tag_commit "$tag")" || fail "the release tag $tag was not found"
prev_tag_sha="$(tag_commit "$prev_tag")" || fail "the release tag $prev_tag was not found"

echo "PULL REQUEST: #$pr_number $pr_url"
echo "  title: $pr_title"
echo "  state: $pr_state, from $pr_head (${pr_sha:0:10}) into $pr_base"
echo "  curl $version, revision $revision, package version $package, release tag $tag"
echo "PREVIOUS PULL REQUEST: #$prev_number $prev_url"
echo "  title: $prev_title"
echo "  state: $prev_state, from $prev_head (${prev_sha:0:10}) into $prev_base"
echo "  curl $prev_version, package version $prev_package, release tag $prev_tag"
echo "HEAD COMMIT: $pr_sha"
echo "PACKAGE VERSION: $package"

# --- Masking the version numbers ------------------------------------------------
# Reads text, prints it with the version numbers of a pull request replaced by
# {PKG} (8.22.0.1), {VER} (8.22.0) and their forms with underscores.
mask_versions() {
    local ver="$1" pkg="$2"
    local ver_re="${ver//./\\.}" pkg_re="${pkg//./\\.}"
    if [ "$pkg" != "$ver" ]; then
        sed -e "s/$pkg_re/{PKG}/g" -e "s/${pkg//./_}/{PKG_}/g" -e "s/$ver_re/{VER}/g" -e "s/${ver//./_}/{VER_}/g"
    else
        # No revision: the package version is the curl version.
        sed -e "s/$ver_re/{PKG}/g" -e "s/${ver//./_}/{PKG_}/g"
    fi
}
mask_this() { mask_versions "$version" "$package"; }
mask_prev() { mask_versions "$prev_version" "$prev_package"; }

# The path a masked path has in each pull request.
this_path() { echo "$1" | sed -e "s/{PKG}/$package/g" -e "s/{PKG_}/${package//./_}/g" -e "s/{VER}/$version/g" -e "s/{VER_}/${version//./_}/g"; }
prev_path() {
    if [ "$prev_package" != "$prev_version" ]; then
        echo "$1" | sed -e "s/{PKG}/$prev_package/g" -e "s/{PKG_}/${prev_package//./_}/g" -e "s/{VER}/$prev_version/g" -e "s/{VER_}/${prev_version//./_}/g"
    else
        echo "$1" | sed -e "s/{PKG}/$prev_version/g" -e "s/{PKG_}/${prev_version//./_}/g"
    fi
}

# --- 1. The changed files -------------------------------------------------------
echo
echo "== 1. CHANGED FILES (each compared with the previous pull request)"
section_status="OK"

begin_file "(the branch)"
if git_ merge-base --is-ancestor "$tag_sha" "$pr_sha"; then
    check OK "the branch starts from the release tag $tag"
    base_sha="$tag_sha"
else
    base_sha="$(git_ merge-base "$tag_sha" "$pr_sha")"
    check ERROR "the branch does not start from the release tag $tag; it is compared from their common commit ${base_sha:0:10}"
fi
end_file

# "<status letter> <path>" of every file a pull request changes, counted from its release tag.
this_files="$(git_ diff --no-renames --name-status "$base_sha" "$pr_sha" | sed 's/\t/ /')"
prev_files="$(git_ diff --no-renames --name-status "$prev_tag_sha" "$prev_sha" | sed 's/\t/ /')"

# Prints the status letter a file has in a list, or nothing.
letter_of() { echo "$1" | awk -v p="$2" '{ s = $1; sub(/^[^ ]+ /, ""); if ($0 == p) print s }'; }

is_build_output() { [[ "$1" =~ ^Compiled/(libcurl_|UiPath\.Curl\.) ]]; }

# The changes of a file of a pull request, from "git diff -U0": a line
# "@ <first line in the new file> <lines removed> <lines added>" for each change,
# followed by its removed (-) and added (+) lines.
changes_of() {
    git_ diff --no-renames -U0 "$1" "$2" -- "$3" | tr -d '\r' | awk '
        /^@@ / {
            split($3, new, ","); start = substr(new[1], 2); added = (new[2] == "") ? 1 : new[2]
            split($2, old, ","); removed = (old[2] == "") ? 1 : old[2]
            print "@ " start " " removed " " added; body = 1; next
        }
        body && /^[-+]/ { print }'
}

# Compares the whole text of a file the two pull requests add.
compare_added_file() {
    local path="$1" this prev difference
    this="$(git_ show "$pr_sha:$(this_path "$path")" | mask_this)"
    prev="$(git_ show "$prev_sha:$(prev_path "$path")" | mask_prev)"
    if [ "$this" = "$prev" ]; then
        if [ "$(git_ rev-parse "$pr_sha:$(this_path "$path")")" = "$(git_ rev-parse "$prev_sha:$(prev_path "$path")")" ]; then
            check OK "identical to the file of the previous pull request"
        else
            check OK "identical to the file of the previous pull request, except the version number"
        fi
    elif [ "$(echo "$this" | tr -d '\r')" = "$(echo "$prev" | tr -d '\r')" ]; then
        check WARN "only the line endings differ from the file of the previous pull request"
    else
        check WARN "differs from the file of the previous pull request"
        difference="$(diff -U2 --label previous --label this <(echo "$prev") <(echo "$this") | tr -d '\r')"
        print_diff "$difference"
    fi
}

# Compares the changes the two pull requests make to an official file.
compare_patched_file() {
    local path="$1" this prev this_lines prev_lines this_at prev_at this_count prev_count far difference
    this="$(changes_of "$base_sha" "$pr_sha" "$path")"
    prev="$(changes_of "$prev_tag_sha" "$prev_sha" "$path")"
    this_count="$(echo "$this" | grep -c '^@ ')"
    prev_count="$(echo "$prev" | grep -c '^@ ')"
    this_at="$(echo "$this" | awk '/^@ / { printf "%s%s", sep, $2; sep = ", " }')"
    prev_at="$(echo "$prev" | awk '/^@ / { printf "%s%s", sep, $2; sep = ", " }')"

    if [ "$this_count" = "$prev_count" ]; then
        check OK "$this_count change(s), as many as in the previous pull request"
        far="$(paste -d' ' <(echo "$this" | awk '/^@ / { print $2 }') <(echo "$prev" | awk '/^@ / { print $2 }') \
            | awk -v t="$LINE_TOLERANCE" '{ d = $1 - $2; if (d < 0) d = -d; if (d > t) n++ } END { print n + 0 }')"
        if [ "$far" = "0" ]; then
            check OK "at line(s) $this_at, about where the previous pull request has them (line(s) $prev_at)"
        else
            check WARN "at line(s) $this_at, more than $LINE_TOLERANCE lines away from the previous pull request (line(s) $prev_at)"
        fi
    else
        check WARN "$this_count change(s) at line(s) $this_at, but the previous pull request has $prev_count at line(s) $prev_at"
    fi

    this_lines="$(echo "$this" | grep -v '^@ ' | mask_this)"
    prev_lines="$(echo "$prev" | grep -v '^@ ' | mask_prev)"
    if [ "$this_lines" = "$prev_lines" ]; then
        check OK "the added and removed lines are the same as in the previous pull request"
    else
        check WARN "the added and removed lines differ from the previous pull request"
        difference="$(diff -U2 --label previous --label this <(echo "$prev_lines") <(echo "$this_lines"))"
        print_diff "$difference"
    fi
}

# The checks that belong to one file only.
check_special() {
    local path="$1" text changes first second total value
    text="$(git_ show "$pr_sha:$path" 2>/dev/null | tr -d '\r')"
    case "$path" in
        include/curl/curlver.h)
            value="$(echo "$text" | awk '$1 == "#define" && $2 == "LIBCURL_VERSION_SUB_PATCH" { print $3 }')"
            if [ "$value" = "$revision" ]; then
                check OK "LIBCURL_VERSION_SUB_PATCH is $revision, the revision"
            else
                check ERROR "LIBCURL_VERSION_SUB_PATCH is '${value:-missing}', but the revision is $revision"
            fi
            value="$(echo "$text" | awk '$1 == "#define" && $2 ~ /^LIBCURL_VERSION_(MAJOR|MINOR|PATCH)$/ { printf "%s%s", sep, $3; sep = "." }')"
            if [ "$value" = "$version" ]; then
                check OK "the official version numbers are $version"
            else
                check ERROR "the official version numbers are $value, not $version"
            fi
            ;;
        lib/libcurl.rc)
            changes="$(changes_of "$base_sha" "$pr_sha" "$path")"
            if [ "$(echo "$changes" | grep -c '^@ ')" != "2" ]; then
                check WARN "2 changes are expected: the version line and the manifest at the end"
                return
            fi
            first="$(echo "$changes" | awk '/^@ / { n++ } n == 1')"
            second="$(echo "$changes" | awk '/^@ / { n++ } n == 2')"
            if [ "$(echo "$first" | head -n 1 | cut -d' ' -f3-)" = "1 1" ] \
                && [ "$(echo "$first" | grep '^+' | sed -e 's/^+//' -e 's/LIBCURL_VERSION_SUB_PATCH/0/')" = "$(echo "$first" | grep '^-' | sed 's/^-//')" ]; then
                check OK "the first change replaces one line and only puts LIBCURL_VERSION_SUB_PATCH in place of 0"
            else
                check WARN "the first change is expected to replace one line and only put LIBCURL_VERSION_SUB_PATCH in place of 0"
                print_diff "$first"
            fi
            total="$(echo "$text" | wc -l | tr -d ' ')"
            read -r _ start removed added <<< "$(echo "$second" | head -n 1)"
            if [ "$removed" = "0" ] && [ $((start + added - 1)) -ge "$total" ] && echo "$second" | grep -q 'RT_MANIFEST'; then
                check OK "the second change only adds lines, from line $start to the end of the file, with the RT_MANIFEST resource"
            else
                check WARN "the second change is expected to only add the manifest, from its first line to the end of the file (it starts at line $start, removes $removed and adds $added lines; the file has $total)"
            fi
            ;;
        CMakeLists.txt)
            changes="$(changes_of "$base_sha" "$pr_sha" "$path")"
            if [ "$(echo "$changes" | grep -c '^@ ')" = "1" ] && echo "$changes" | grep -q 'UiPathConfig.cmake'; then
                check OK "a single change, which includes UiPathConfig.cmake"
            else
                check WARN "a single change, the include of UiPathConfig.cmake, is expected"
            fi
            ;;
        UiPath.Curl.nuspec)
            if echo "$text" | grep -q "<version>$package</version>"; then
                check OK "the package version is $package"
            else
                check ERROR "the package version is not $package: $(echo "$text" | grep '<version>' | head -n 1 | sed 's/^ *//')"
            fi
            if echo "$text" | grep -q "branch=\"${package//./_}\""; then
                check OK "the repository branch is ${package//./_}"
            else
                check WARN "the repository branch is not ${package//./_}: $(echo "$text" | grep -o 'branch="[^"]*"' | head -n 1)"
            fi
            ;;
        my_BuildAll.cmd)
            value="$(echo "$text" | sed -n 's/^set CRT_VERSION=//p' | head -n 1)"
            if [ "$value" = "$package" ]; then
                check OK "CRT_VERSION is $package"
            else
                check ERROR "CRT_VERSION is '${value:-missing}', not $package"
            fi
            ;;
    esac
}

# The headers of Compiled/curl: one entry for the folder.
compare_headers() {
    local this prev names name this_blob prev_blob source_blob
    local added="" removed="" modified="" intact="" not_copy="" not_compiled=""
    begin_file "Compiled/curl/ (the headers, as one entry)"
    this="$(git_ ls-tree -r "$pr_sha" Compiled/curl/ | awk '{ blob = $3; sub(/^[^\t]*\tCompiled\/curl\//, ""); print blob " " $0 }')"
    prev="$(git_ ls-tree -r "$prev_sha" Compiled/curl/ | awk '{ blob = $3; sub(/^[^\t]*\tCompiled\/curl\//, ""); print blob " " $0 }')"
    names="$(printf '%s\n%s\n' "$this" "$prev" | awk 'NF { print $2 }' | sort -u)"
    for name in $names; do
        this_blob="$(echo "$this" | awk -v n="$name" '$2 == n { print $1 }')"
        prev_blob="$(echo "$prev" | awk -v n="$name" '$2 == n { print $1 }')"
        if [ -z "$prev_blob" ]; then added="$added $name"
        elif [ -z "$this_blob" ]; then removed="$removed $name"
        elif [ "$this_blob" != "$prev_blob" ]; then modified="$modified $name"
        else intact="$intact $name"
        fi
        if [ -n "$this_blob" ]; then
            source_blob="$(git_ rev-parse -q --verify "$pr_sha:include/curl/$name" 2>/dev/null)"
            [ "$this_blob" = "$source_blob" ] || not_copy="$not_copy $name"
        fi
    done
    for name in $(git_ ls-tree --name-only "$pr_sha" include/curl/ | sed 's#.*/##' | grep '\.h$'); do
        echo "$this" | awk -v n="$name" '$2 == n { found = 1 } END { exit !found }' || not_compiled="$not_compiled $name"
    done

    if [ -z "$this" ]; then
        check ERROR "the pull request has no Compiled/curl/ folder"
    else
        check OK "$(echo "$this" | wc -l | tr -d ' ') headers, against the previous pull request: $(echo $added | wc -w | tr -d ' ') added, $(echo $removed | wc -w | tr -d ' ') removed, $(echo $modified | wc -w | tr -d ' ') modified, $(echo $intact | wc -w | tr -d ' ') intact"
        echo "  added:${added:- none}"
        echo "  removed:${removed:- none}"
        echo "  modified:${modified:- none}"
        echo "  intact:${intact:- none}"
        if [ -z "$not_copy" ]; then
            check OK "every header is an exact copy of the one in include/curl/ of this pull request"
        else
            check ERROR "not an exact copy of the header in include/curl/:$not_copy"
        fi
        [ -z "$not_compiled" ] || check WARN "headers of include/curl/ that are not in Compiled/curl/:$not_compiled"
    fi
    end_file
}

# The masked paths of both pull requests, without the headers of Compiled/curl.
paths="$( { echo "$this_files" | sed 's/^[^ ]* //' | mask_this; echo "$prev_files" | sed 's/^[^ ]* //' | mask_prev; } \
    | grep -v '^Compiled/curl/' | grep -v '^$' | sort -u)"
headers_done=""

while IFS= read -r path; do
    # The headers go where Compiled/curl/ sorts among the other paths.
    if [ -z "$headers_done" ] && [[ "$path" > "Compiled/curl/" ]]; then
        compare_headers
        headers_done="yes"
    fi

    this_letter="$(letter_of "$this_files" "$(this_path "$path")")"
    prev_letter="$(letter_of "$prev_files" "$(prev_path "$path")")"
    begin_file "$(this_path "$path")"

    if [ -z "$this_letter" ]; then
        if is_build_output "$path"; then
            check ERROR "missing: the previous pull request has $(prev_path "$path")"
        else
            check WARN "not changed by this pull request, but the previous one changes it"
        fi
    elif [ -z "$prev_letter" ]; then
        check WARN "new: the previous pull request does not change this file"
        if ! is_build_output "$path"; then
            print_diff "$(git_ diff --no-renames "$base_sha" "$pr_sha" -- "$(this_path "$path")" | tr -d '\r' | sed '1,/^+++ /d')"
        fi
    elif is_build_output "$path"; then
        check OK "build output, the equivalent of $(prev_path "$path") of the previous pull request ($(git_ cat-file -s "$pr_sha:$(this_path "$path")") bytes, previous $(git_ cat-file -s "$prev_sha:$(prev_path "$path")") bytes)"
    elif [ "$this_letter" = "A" ] && [ "$prev_letter" = "A" ]; then
        echo "  kind: a UiPath file, not in the official curl"
        compare_added_file "$path"
        check_special "$path"
    elif [ "$this_letter" = "D" ] || [ "$prev_letter" = "D" ]; then
        check WARN "deleted by one of the pull requests (this one: $this_letter, the previous one: $prev_letter)"
    else
        echo "  kind: an official curl file, patched"
        [ "$this_letter" = "$prev_letter" ] || check WARN "this pull request has it as $this_letter, the previous one as $prev_letter"
        compare_patched_file "$path"
        check_special "$path"
    fi
    end_file
done <<< "$paths"
[ -n "$headers_done" ] || compare_headers

# The generator and the toolset curl is built with: a check of its own.
# They must be the ones of the latest Driver (Common/DriverCppToolset.props on its develop branch).
EXPECTED_GENERATOR='-G "Visual Studio 18 2026" -T v145'
begin_file "(the build toolset, from my_build_curl.cmd)"
build_script="$(git_ show "$pr_sha:my_build_curl.cmd" 2>/dev/null | tr -d '\r')"
if [ -z "$build_script" ]; then
    check ERROR "my_build_curl.cmd is not in the pull request, so the toolset cannot be checked"
else
    # The -G options of the lines that are not comments.
    generators="$(echo "$build_script" | grep -iv '^[[:space:]]*rem\b' | grep -o -- '-G "[^"]*"\( *-T *[A-Za-z0-9_]*\)\?' | sed 's/  */ /g')"
    count="$(echo "$generators" | grep -c . || true)"
    different="$(echo "$generators" | grep -vxF -- "$EXPECTED_GENERATOR" | sort -u | paste -sd ';' - | sed 's/;/; /g')"
    if [ "$count" = "0" ]; then
        check ERROR "no cmake command with a -G option was found; $EXPECTED_GENERATOR is expected"
    elif [ -n "$different" ]; then
        check ERROR "curl is built with: $different. It must be $EXPECTED_GENERATOR (Visual Studio 2026 with the v145 toolset, the same as the latest Driver)"
    elif [ "$count" != "2" ]; then
        check WARN "$count cmake commands have $EXPECTED_GENERATOR; 2 are expected, one for x86 and one for x64"
    else
        check OK "both cmake commands (x86 and x64) have $EXPECTED_GENERATOR: Visual Studio 2026 with the v145 toolset, the same as the latest Driver"
    fi
fi
end_file

echo
echo "SECTION 1: $section_status"

# --- 2. The title and the commits -----------------------------------------------
echo
echo "== 2. TITLE AND COMMITS"
section_status="OK"
file_status="OK"

expected_title="$(echo "$prev_title" | sed "s/${prev_version//./\\.}/$version/g")"
if [ "$pr_title" = "$expected_title" ]; then
    check OK "the title is '$pr_title', the title of the previous pull request with the new version"
else
    check ERROR "the title is '$pr_title', expected '$expected_title' (the title of the previous pull request with the new version)"
fi

commits="$(gh pr view "$pr_number" --repo "$slug" --json commits --jq '.commits[] | [.oid, .messageHeadline] | @tsv' 2>/dev/null)"
commit_count="$(echo "$commits" | grep -c .)"
if [ "$commit_count" = "2" ]; then
    check OK "the pull request has exactly 2 commits"
else
    check ERROR "the pull request has $commit_count commits, not 2"
fi
echo "$commits" | awk -F'\t' '{ print "  commit " NR ": " substr($1, 1, 10) " " $2 }'

first_message="$(echo "$commits" | sed -n '1p' | cut -f2)"
second_message="$(echo "$commits" | sed -n '2p' | cut -f2)"
second_sha="$(echo "$commits" | sed -n '2p' | cut -f1)"

if [ "$revision" = "1" ]; then
    expected_first="Port curl $prev_package changes to $package"
    if [ "$first_message" = "$expected_first" ]; then
        check OK "the first commit message is '$first_message'"
    else
        check ERROR "the first commit message is '$first_message', expected '$expected_first'"
    fi
else
    check WARN "the first commit message is '$first_message': a later revision carries a fix, so its message is not checked"
fi

if [ "$second_message" = "Added compiled stuff to git" ]; then
    check OK "the second commit message is '$second_message'"
else
    check ERROR "the second commit message is '$second_message', expected 'Added compiled stuff to git'"
fi

if [ "$commit_count" = "2" ]; then
    outside="$(git_ diff --no-renames --name-only "$second_sha^" "$second_sha" | grep -v '^Compiled/' | tr '\n' ' ')"
    in_first="$(git_ diff --no-renames --name-only "$base_sha" "$second_sha^" | grep '^Compiled/' | grep -v '^Compiled/curl\.targets$' | tr '\n' ' ')"
    if [ -z "$outside" ] && [ -z "$in_first" ]; then
        check OK "the second commit has only the build output of Compiled/, and the first one has none of it"
    else
        [ -z "$outside" ] || check WARN "the second commit also changes files outside Compiled/: $outside"
        [ -z "$in_first" ] || check WARN "the first commit already has build output: $in_first"
    fi
fi

echo
echo "SECTION 2: $section_status"
echo
echo "RESULT: COLLECTED: pull request #$pr_number (curl $package) compared with #$prev_number (curl $prev_package)"

#!/usr/bin/env bash
# Prints the description of the pull request of a curl build: the template
# pr-description.md, which sits next to this script, with its {{PLACEHOLDERS}}
# filled in.
#
# Usage:
#   render-pr-description.sh --curl-version 8.23.0 --revision 1 \
#       --previous-pr https://github.com/paul-neata-uipath/curl/pull/9 \
#       --dumpbin 'C:\Program Files\...\bin\Hostx64\x86\dumpbin.exe' \
#       [--template other-template.md]
#
# Exit code: 0 when the description was printed, 2 on a wrong call.

set -u

fail() {
    echo "render-pr-description.sh: $1" >&2
    exit 2
}

template="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pr-description.md"
curl_version=""
revision=""
previous_pr=""
dumpbin=""

while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || fail "$1 needs a value"
    case "$1" in
        --curl-version) curl_version="$2" ;;
        --revision)     revision="$2" ;;
        --previous-pr)  previous_pr="$2" ;;
        --dumpbin)      dumpbin="$2" ;;
        --template)     template="$2" ;;
        *)              fail "unknown option $1" ;;
    esac
    shift 2
done

echo "$curl_version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "--curl-version must look like 8.23.0"
echo "$revision" | grep -Eq '^[1-9][0-9]*$' || fail "--revision must be a number, starting from 1"
[ -n "$previous_pr" ] || fail "--previous-pr is missing"
[ -n "$dumpbin" ] || fail "--dumpbin is missing"
[ -f "$template" ] || fail "the template $template does not exist"

underscored="$(echo "$curl_version" | sed 's/\./_/g')"
version_branch="my_curl-$underscored"

text="$(cat "$template")"

# Replaces every {{NAME}} with the value, which is taken as it is: a path has
# backslashes, and they must not be read as escapes.
fill() {
    text="${text//"{{$1}}"/"$2"}"
}

fill CURL_VERSION         "$curl_version"
fill CURL_TAG             "curl-$underscored"
fill VERSION_BRANCH       "$version_branch"
fill REVISION_BRANCH      "${version_branch}_$revision"
fill NEXT_REVISION_BRANCH "${version_branch}_$((revision + 1))"
fill PACKAGE_VERSION      "$curl_version.$revision"
fill DUMPBIN              "$dumpbin"
fill PREVIOUS_PR          "$previous_pr"

case "$text" in
    *"{{"*) fail "the template has a placeholder this script does not know: $(echo "$text" | grep -o '{{[^}]*}}' | sort -u | tr '\n' ' ')" ;;
esac

printf '%s\n' "$text"

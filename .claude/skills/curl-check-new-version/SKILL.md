---
name: curl-check-new-version
description: Check whether the official curl has a newer stable release than the last one handled in this fork. The last handled version is read from the fork's branches named like my_curl-8_22_0_1, and is compared with the highest release tag of https://github.com/curl/curl (release candidates excluded). Reports the new version against the last handled one, or that there is no new version. Runs on the local machine and in a cloud session started by a scheduled task. **Use when** (1) checking if a new curl has to be handled, (2) a scheduled task asks for the curl version check. **Example phrases** "curl-check-new-version", "is there a new curl version?", "check for a new curl release"
model: opus
---

Report whether the official curl has a newer stable release than the last version handled in this fork.

## Run

Run the script with the Bash tool (Git Bash on Windows, bash on Linux). It takes no arguments and works from any directory:

```bash
bash .claude/skills/curl-check-new-version/check-curl-version.sh
```

Do not start it from PowerShell: there `bash` can be the WSL launcher, which does not see the repo the same way.

The script needs `git` and network access to github.com. It changes nothing in the repo and does not fetch.

## What it does

1. **Last handled version.** A curl version is handled when the fork has a branch for it, named `my_curl-<major>_<minor>_<patch>` with an optional `_<revision>`: `my_curl-8_22_0`, `my_curl-8_22_0_1`. The script collects these branches from the local clone (local and remote-tracking branches) and from the `origin` remote, and takes the highest version. Branches with any other suffix, such as `my_curl-8_18_0_temp`, are left out. The revision is not part of the curl version: branch `my_curl-8_22_0_1` is curl `8.22.0`.
2. **Latest stable version.** It lists the tags of https://github.com/curl/curl and keeps only the stable release tags, of the form `curl-8_23_0`. Release candidates (`rc-8_24_0-1`), old pre-releases (`curl-7_9_7-pre2`) and `tiny-curl-*` tags are left out. The highest version wins. If the tag list cannot be read, it falls back to the repository's "latest release" link.
3. **Compare.** It prints the highest handled branch, both versions, and a final line that starts with `RESULT:`.

## Report

Base the answer on the `RESULT:` line and keep it to one or two sentences:

| `RESULT:` line | Exit code | Say |
|----------------|-----------|-----|
| `NEW VERSION AVAILABLE` | 0 | A new curl version is available: the new version, the last handled version, and the branch it was read from. |
| `NO NEW VERSION` | 0 | There is no new curl version: the last handled version and the latest stable release. |
| `ERROR` | 2 | The check could not be made, with the reason from the script. Never report "no new version" in this case. |

If the output has a `note:` line saying the branches of `origin` could not be listed, add that the last handled version comes from the local clone only and may be out of date.

When a scheduled task asks for the result to be sent somewhere (a Slack message, for example), send that same short report.

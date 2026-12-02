---
name: curl-check-new-version
description: Check whether the official curl has a newer stable release than the last one handled in this fork, and how far the work on the handled version is. The last handled version is read from the fork's version branches named like my_curl-8_22_0, and is compared with the highest release tag of https://github.com/curl/curl (release candidates excluded). The development status comes from the revision branch (my_curl-8_22_0_1) and its pull request. Reports the new version against the last handled one, or that there is no new version, plus the status - started, in progress (the revision branch is not merged yet; with the pull request link, or the branch link when there is no pull request) or finished (merged; with the pull request link). Runs on the local machine and in a cloud session started by a scheduled task. **Use when** (1) checking if a new curl has to be handled, (2) checking how far the work on the current curl version is, (3) a scheduled task asks for the curl version check. **Example phrases** "curl-check-new-version", "is there a new curl version?", "check for a new curl release", "is the curl build in progress?"
model: opus
---

Report whether the official curl has a newer stable release than the last version handled in this fork, and how far the work on the handled version is.

Runs on Windows and on Linux.

## Run

Run the script with the Bash tool (Git Bash on Windows, bash on Linux). It takes no arguments and works from any directory:

```bash
bash .claude/skills/curl-check-new-version/check-curl-version.sh
```

Do not start it from PowerShell: there `bash` can be the WSL launcher, which does not see the repo the same way.

The script needs `git` and network access to github.com. It uses `gh` when it is installed and logged in, and works without it. It changes nothing in the repo and does not fetch.

## What it does

1. **Last handled version.** A curl version is handled when the fork has a version branch for it, named `my_curl-<major>_<minor>_<patch>`: `my_curl-8_22_0`. The script collects these branches from the local clone (local and remote-tracking branches) and from the `origin` remote, and takes the highest version. Branches with anything after the three numbers are left out here: the revision branches (`my_curl-8_22_0_1`) and branches such as `my_curl-8_18_0_temp`.
2. **Latest stable version.** It lists the tags of https://github.com/curl/curl and keeps only the stable release tags, of the form `curl-8_23_0`. Release candidates (`rc-8_24_0-1`), old pre-releases (`curl-7_9_7-pre2`) and `tiny-curl-*` tags are left out. The highest version wins. If the tag list cannot be read, it falls back to the repository's "latest release" link.
3. **Development status of the handled version.** The version branch `my_curl-8_22_0` starts at the commit of the official release tag `curl-8_22_0`. The work is done on a revision branch, `my_curl-8_22_0_1`, which is merged into the version branch through a pull request. So something is merged into the version branch exactly when it is no longer at the commit of the release tag, and the script compares the two commits. It also looks for the revision branch of the handled version (the highest revision if there are more) and for a pull request in the fork:

   | Found | Status |
   |-------|--------|
   | Something is merged into the version branch | Development finished |
   | Nothing merged, a revision branch, with or without a pull request | Development in progress |
   | Nothing merged, no revision branch | Development started |

   Finished means merged: an open pull request is still work in progress. A merged version stays finished when its revision branch was deleted afterwards.

   With `gh` the pull request is found by the branch it was merged into, or by its head branch, and its state (merged, open, closed without merging) is printed. Without `gh` it is found among the fork's `refs/pull/<number>/head` refs, as the one that points at the same commit as the revision branch; the state is then not known, and a pull request whose branch was deleted cannot be found.
4. **Compare.** It prints the highest version branch, both versions, a line that starts with `STATUS:`, and a final line that starts with `RESULT:`. When there is a new version, it prints before the `RESULT:` line the skills to run next, in lines that start with `NEXT:`.

## Report

Base the answer on the `RESULT:` and `STATUS:` lines and keep it to two or three sentences.

First the result:

| `RESULT:` line | Exit code | Say |
|----------------|-----------|-----|
| `NEW VERSION AVAILABLE` | 0 | A new curl version is available: the new version, the last handled version, and the branch it was read from. After the development status, add the skills to run next (see "What to run next"). |
| `NO NEW VERSION` | 0 | There is no new curl version: the last handled version and the latest stable release. |
| `ERROR` | 2 | The check could not be made, with the reason from the script. Never report "no new version" in this case. There is no `STATUS:` line. |

Then the development status of the last handled version (not of the new one):

| `STATUS:` line | Say |
|----------------|-----|
| `DEVELOPMENT STARTED` | Development started for that version. Add nothing else. |
| `DEVELOPMENT IN PROGRESS` | Development is in progress: the revision branch is not merged into the version branch yet. Give the GitHub link of the pull request from the line, and its state when the line has one. If the line says the branch has no pull request, say that and give the link of the revision branch instead. If the line says the branch is only in the local clone, say that instead of a link. |
| `DEVELOPMENT FINISHED` | Development is finished, with the GitHub link of the pull request from the line, and its state when the line has one. If the line says the pull request was not found, say it is finished and give no link. |
| `UNKNOWN` | It is not known whether the development is finished, with the reason from the line, and the pull request or branch link when the line has one. |

With `NO NEW VERSION` and `DEVELOPMENT FINISHED` together, the fork is up to date with the official curl and nothing has to be done: say so.

With `NO NEW VERSION` and `DEVELOPMENT IN PROGRESS` together, there is nothing new to build, but the work on the handled version is not done: say that its pull request is still to be merged.

### What to run next

With `NEW VERSION AVAILABLE` the output has lines that start with `NEXT:`, before the `RESULT:` line. They list the skills that handle the new version, in order, each with the repository it is in:

| Skill | What it does | Where it is |
|-------|--------------|-------------|
| B) `/curl-build-new-version` | Builds the new version (steps 1 to 11 of the recipe) and opens the pull request. Windows only. | This fork, branch `uipath_skills` |
| C) `/curl-verify <pull request link>` | Reviews the pull request opened by B) and posts the result as a comment on it. | This fork, branch `uipath_skills` |
| D) `/curl-update-in-driver <pull request link>` | Takes the link of the pull request opened by B). Publishes the curl package to the UiPath-Internal feed if it is not there (step 12 of the recipe) and opens a draft pull request in Driver for each branch the user chooses (step 13). Windows. | Not in a repository: a folder on Paul Neata's local machine |

End the report with this list: the three skills as B), C) and D), one line each, with what the skill does and its repository (the link and the branch, as the `NEXT:` lines give them). For C) and D) say that the skill takes the link of the pull request. Propose them only: do not run any of them unless asked. This list is on top of the two or three sentences of the report.

There are no `NEXT:` lines with `NO NEW VERSION` or `ERROR`: propose nothing then.

If the output has a `note:` line saying the branches of `origin` could not be listed, add that the last handled version comes from the local clone only and may be out of date.

When a scheduled task asks for the result to be sent somewhere (a Slack message, for example), send that same short report, status included, and with the list of the skills to run next when there is a new version.

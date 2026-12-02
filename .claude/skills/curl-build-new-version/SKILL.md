---
name: curl-build-new-version
description: Build a new official curl version for UiPath in this fork - steps 1 to 11 of the build recipe kept in the pull requests of the fork (https://github.com/paul-neata-uipath/curl/pull/9 is the last one). Creates the version branch (my_curl-8_23_0) from the official release tag and the revision branch (my_curl-8_23_0_1), ports the UiPath build changes from the previous version, builds libcurl_x86.dll, libcurl_x64.dll and the UiPath.Curl nupkg with my_BuildAll.cmd, verifies the binaries, pushes, and opens the pull request with the whole recipe (steps 1 to 14) as its description. Steps 12 to 14 (publish the nupkg, the Driver pull request, the merge) are left to the user. Runs only on a Windows machine with Visual Studio and CMake, not in a cloud session; nuget.exe comes with the skill. **Use when** (1) a new curl version has to be built for the Driver, (2) /curl-check-new-version reported a new version and the user wants it handled, (3) a build of a new version stopped half way and has to be continued. **Example phrases** "curl-build-new-version", "build the new curl version", "curl-build-new-version 8.23.0", "continue the curl build"
model: opus
---

Build a new official curl version for UiPath: do steps 1 to 11 of the recipe below and open the pull request. The recipe is the description of every pull request of this fork; `pr-description.md` in this folder is its template, and the description of the new pull request is made from it.

Argument: the curl version to build, such as `8.23.0`. Without it, build the latest stable curl version.

Runs on Windows only: the build needs Visual Studio. On Linux, or in a cloud session, stop and say so.

## Rules

- **Do the steps as the recipe has them**, with the same commands, branch names and commit messages. Change only what has to follow the version or the machine: the version numbers, and the location of Visual Studio, dumpbin.exe and nuget.exe.
- **Check before each step whether it is already done, and skip what is.** The clone exists, the `upstream` remote may already be added, a tag may already be fetched or pushed, a branch may already exist locally or on `origin` or be the one checked out, a commit may already be made, the pull request may already be open. A build that stopped half way is continued from the first step that is not done, never started again from step 1.
- **Never throw away work the user has not committed.** Step 1 has `git checkout .` and `git clean -fd .`. Run `git status --short` first. The untracked folders `build_x86/` and `build_x64/` are build output and can go. For anything else that would be lost, stop and show the list to the user.
- **Every pull request goes to the fork.** Always pass `--repo <fork>` to `gh`, where `<fork>` is the `owner/repo` of the `origin` remote (`paul-neata-uipath/curl`). Without it `gh` targets the parent repository, `curl/curl`. If `<fork>` is `curl/curl`, stop.
- **Stop on the first failure** of a build, a verification or a push, and report it with the output. Do not push or open the pull request after a failed build or verification.
- Invoking this skill is the go-ahead to push the two branches and the tags to `origin` and to open the pull request. Do not merge anything, do not publish the nupkg, and do not touch the Driver repository.

## Names

For curl `8.23.0`, with `8.22.0` the previous version handled in the fork:

| Name | Value |
|------|-------|
| Release tag | `curl-8_23_0` |
| Version branch | `my_curl-8_23_0` |
| Revision branch | `my_curl-8_23_0_1` |
| Package version | `8.23.0.1` (the fourth number is the revision, never 0) |
| Previous package version | `8.22.0.1` (the highest revision of the previous version) |
| Pull request title | `Setup UiPath.Curl from original curl/curl 8.23.0 tag` |

## Before step 1

1. **Keep a copy of this skill.** Its files are only on the `uipath_skills` branch, and they leave the working tree as soon as another branch is checked out. Copy this folder to a new folder outside the repository (the session scratchpad, or `mktemp -d`) and use that copy from here on. If the folder is not on disk, take it from git: `git archive origin/uipath_skills .claude/skills/curl-build-new-version | tar -x -C <folder>`.
2. **Find the versions.** While still on `uipath_skills`, run `bash .claude/skills/curl-check-new-version/check-curl-version.sh`: it prints the latest stable curl, the last handled version and its branch, and the status of that version with its pull request link. If the script is not on disk, take the version from the argument or from the name of the current `my_curl-` branch, and the previous version from the highest lower `my_curl-<major>_<minor>_<patch>` branch of `origin`.
3. **Decide what there is to do.**
   - The version branch does not exist: a new build, revision 1, from step 1.
   - The version branch exists and nothing is merged into it (it is at the commit of the release tag): a build that was started. Continue it on its revision branch, from the first step that is not done.
   - The version branch has something merged: this version is finished. Stop and say so. A further fix of the same version (`_2`) is not what this skill does.
4. **Check the tools**, before anything is pushed:
   - Visual Studio: `"C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe" -latest -prerelease -products * -property installationPath`, and `-property catalog_productLineVersion` for its number. It must be Visual Studio 2026 (number 18) with the v145 toolset installed: a folder `VC\Tools\MSVC\14.5*` under the installation path. This is what the latest Driver is built with. If it is missing, stop: do not build with another Visual Studio or toolset.
   - CMake: `cmake --version`.
   - nuget.exe: the `nuget.exe` in the copy of this skill. It is committed on the `uipath_skills` branch, so the build does not need a clone of the Driver repository.
   - `gh auth status`.

   If a tool is missing, stop and say which one.

## Steps 1 to 11

The numbers are the ones of the recipe. Run the git commands with the Bash tool from the repository root.

**1, 2. Update the clone.** Only for a new build; when continuing, check out the revision branch instead. After the check of the Rules:

```bash
git fetch
git checkout .
git clean -fd .
git checkout master
git pull
```

**3. Create the version branch from the release tag.** Add the `upstream` remote only if `git remote get-url upstream` fails; if it exists, it must point at `curl/curl`.

```bash
git remote add upstream git@github.com:curl/curl.git
git fetch upstream
git checkout tags/curl-8_23_0
git checkout -b my_curl-8_23_0
git push origin --tag
git push --set-upstream origin my_curl-8_23_0
```

If `git fetch upstream` did not bring the tag, run `git fetch upstream --tags`. If the version branch already exists, check it out instead of creating it.

**4. Create the revision branch:** `git checkout -b my_curl-8_23_0_1`, or check it out if it exists.

**5. Port the UiPath build changes from the previous version.** They are the difference between the previous release tag and the previous version branch, without the build output in `Compiled/` (`Compiled/curl.targets` is not build output and is ported):

```bash
git diff --stat curl-8_22_0 origin/my_curl-8_22_0 -- . ':!Compiled/curl/' ':!Compiled/*.nupkg' ':!Compiled/libcurl_*'
git diff --binary curl-8_22_0 origin/my_curl-8_22_0 -- . ':!Compiled/curl/' ':!Compiled/*.nupkg' ':!Compiled/libcurl_*' | git apply --3way
```

The first command lists what will be ported: `Compiled/curl.targets` must be in the list, and nothing else from `Compiled/`.

If nothing is merged into the previous version branch, use its highest revision branch in place of it. Where a file does not apply cleanly, keep the new official code and add the UiPath changes to it by hand.

Make the changes below with the Edit tool, not with `sed -i`: `UiPath.Curl.nuspec`, `my_BuildAll.cmd` and `my_build_curl.cmd` have CRLF line endings, and `sed -i` of Git Bash rewrites the whole file with LF. After the changes, `git diff --stat` must show only a few lines for each file. Then:

- **Set the version** in the four files of the recipe: `UiPath.Curl.nuspec` (`<version>8.23.0.1</version>` and `branch="8_23_0_1"`), `my_BuildAll.cmd` (`set CRT_VERSION=8.23.0.1`), `include/curl/curlver.h` (`LIBCURL_VERSION_SUB_PATCH` is the revision; the three numbers above it come from the official code and must already be the new version) and `lib/libcurl.rc` (it takes the version from `curlver.h`; check the UiPath manifest block is there).
- **Set the location of Visual Studio** of this machine: `set VS=` in `my_build_curl.cmd` is the installation path found above.
- **Build with Visual Studio 2026 and the v145 toolset**, the same as the latest Driver (`<PlatformToolset>v145</PlatformToolset>` in `Common/DriverCppToolset.props` on the Driver develop branch). The two `cmake ..` commands of `my_build_curl.cmd` must have `-G "Visual Studio 18 2026" -T v145`. The script of 8.22.0.1 has `-T v143`: change it in both commands, and change the comments of the script that name the v143 toolset so they name v145 and the Driver. If the script already has `-T v145`, leave it as it is.
- **Use the nuget.exe of the `uipath_skills` branch** in `my_BuildAll.cmd`. If the script still has the line `set NUGET_EXE=c:\src\driver\.nuget\nuget.exe`, comment it and put the new location under it, with a comment that says where that nuget.exe comes from:

  ```bat
  rem set NUGET_EXE=c:\src\driver\.nuget\nuget.exe
  rem nuget.exe is the one committed on the uipath_skills branch of this repository (.claude\skills\curl-build-new-version\nuget.exe); /curl-build-new-version puts it here for the build
  set NUGET_EXE="%~dp0.claude\skills\curl-build-new-version\nuget.exe"
  ```

  If the script already has these lines, leave them as they are.
- **Check nothing of the previous version is left:** search the ported files for `8.22.0` and `8_22_0`.
- **Check the list of files** against the one in step 5 of `pr-description.md`. If the port has other files now, change that list in the description of the new pull request. Do the same for the notes of step 6 if the generator or the toolset changed.

**6.** The notes of the recipe. Before a second build, delete everything in `Compiled/` except `curl.targets`.

**7. Commit:** `git add . && git commit -m "Port curl 8.22.0.1 changes to 8.23.0.1"`. Look at `git status --short` before it: only the ported files may be there.

**8. Build.** First put nuget.exe where `my_BuildAll.cmd` looks for it: copy it from the copy of this skill to `.claude\skills\curl-build-new-version\nuget.exe` in the working tree. The revision branch does not have that file, and `*.exe` is in `.gitignore`, so git does not see it: check with `git status --short` that it is not listed.

Then, with the PowerShell tool, with a timeout of 10 minutes (the build takes 2 to 3). `<repository root>` is the Windows path of the clone, such as `C:\src\curl`:

```powershell
Set-Location <repository root>
cmd /c "set NoDefaultCurrentDirectoryInExePath=&& my_BuildAll.cmd" > "$env:TEMP\curl_build.log" 2>&1; "exit code: $LASTEXITCODE"
Select-String -Path "$env:TEMP\curl_build.log" -Pattern 'SUCCEEDED|FAILED|\*\*\* ERROR|Successfully created|compiler identification' | ForEach-Object { $_.Line }
```

Keep both parts of the command as they are:

- `Set-Location`: the PowerShell tool is not always in the repository root, and then `my_BuildAll.cmd` is not found.
- `set NoDefaultCurrentDirectoryInExePath=&&` (no space before `&&`): Claude Code sets this variable to 1, and with it `cmd` does not look for a script in the current folder. `my_BuildAll.cmd` calls `my_build_curl.cmd` by its name alone, so without this the build stops at once with `'my_build_curl.cmd' is not recognized as an internal or external command` and `*** ERROR: cannot build curl`. Clearing the variable for this one `cmd` puts the usual lookup back. Do not change the build scripts for it.

The whole output goes to the log file; read the file when the build fails. The build is good when the exit code is 0 and the output has `Compile script SUCCEEDED` and the two packages are in `Compiled/`. The `compiler identification` lines must say `MSVC 19.5x`, the compiler of the v145 toolset. Delete the nuget.exe put in the working tree after the build, good or not.

**9. Commit the build output:** `git add . && git commit -m "Added compiled stuff to git"`. The files must be the ones in step 9 of the recipe: the two `UiPath.Curl.8.23.0.1` packages, `Compiled/curl/`, and the `.dll`, `.lib` and `.pdb` of `libcurl_x64` and `libcurl_x86`.

**10. Verify the binaries** with the copy of `verify-binaries.ps1`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File <copy>\verify-binaries.ps1 -CompiledDir Compiled -Version 8.23.0.1
```

It checks, for both binaries, the version from the file properties, that the binary is not linked on the C runtime, and that it has a single `RT_MANIFEST` resource, with ID 2, holding the correct manifest. Go on only when the last line is `RESULT: PASSED`. Keep the `dumpbin:` line: that path goes into the description.

**11. Push and open the pull request.**

```bash
git push --set-upstream origin my_curl-8_23_0_1
```

Make the description from the template, with the copy of `render-pr-description.sh`:

```bash
bash <copy>/render-pr-description.sh --curl-version 8.23.0 --revision 1 \
    --previous-pr https://github.com/paul-neata-uipath/curl/pull/9 \
    --dumpbin '<the dumpbin path of step 10>' > <copy>/description.md
```

- **The previous pull request** is the one merged into the previous version branch: `gh pr list --repo <fork> --base my_curl-8_22_0 --state merged --json number,url`, the highest number. If there is none, the one made from its revision branch (`--head my_curl-8_22_0_1 --state all`). The description ends with `See previous PR that did this: <its link>`.
- **Steps 12 to 14** are in the description as the template has them. They have no links yet: step 13 says the Driver pull request link is to be added.
- **The last section** of the description says how the build is done automatically: the four skills, and the system each one runs on. It comes from the template as it is.
- Change in `description.md` only what the checks of step 5 asked for. After it, add the attribution lines your session asks for at the end of a pull request description, if any.

If `gh pr list --repo <fork> --head my_curl-8_23_0_1 --state all` already shows a pull request, do not open another one: report its link. Otherwise:

```bash
gh pr create --repo <fork> --base my_curl-8_23_0 --head my_curl-8_23_0_1 \
    --title "Setup UiPath.Curl from original curl/curl 8.23.0 tag" --body-file <copy>/description.md
```

## Report

Lead with the pull request link, or with the step that failed and its output. Then, in a few lines:

- the curl version built, the package version, and the two branches
- that the binaries passed the verification, or which check failed
- anything changed besides the versions: tool locations, files that did not port cleanly, a changed file list
- what comes next: `/curl-verify <the pull request link>` reviews the pull request (it goes back to the `uipath_skills` branch by itself). Then `/curl-update-in-driver <the pull request link>`, a skill of the user's own machine, not of this repository, does step 12 (publishes `Compiled\UiPath.Curl.8.23.0.1.nupkg` if it is not on the feed) and step 13 (the draft Driver pull requests, whose links it puts into step 13 of the description). After that it is the user's turn: test the Driver, and step 14 (merge the pull request)

Delete the copy of the skill when done.

**The very last line of the report says which branch the clone is on now.** The skill starts on `uipath_skills` and leaves the clone on another branch, and the user has to know it. Take the name from `git branch --show-current`, after everything else is done, and end the report with it, as a line of its own:

> You are now on the branch `my_curl-8_23_0_1` (the packages are here). The skills are not in the working tree on this branch: `git checkout uipath_skills` brings them back.

Say it also when the skill stopped on a failure or half way: name the branch the clone was left on, whichever it is. If it is still `uipath_skills`, say that instead, and leave out the part about bringing the skills back.

## Files

| File | What it is |
|------|------------|
| `pr-description.md` | The recipe, steps 1 to 14: the template of the pull request description. Edit it to change what the next pull requests say. `{{CURL_VERSION}}`, `{{CURL_TAG}}`, `{{VERSION_BRANCH}}`, `{{REVISION_BRANCH}}`, `{{NEXT_REVISION_BRANCH}}`, `{{PACKAGE_VERSION}}`, `{{DUMPBIN}}` and `{{PREVIOUS_PR}}` are filled in by the script. |
| `render-pr-description.sh` | Prints the description for a version, from the template. |
| `verify-binaries.ps1` | Step 10: verifies the binaries in `Compiled/`, each check with two tools. `/curl-verify` uses it too. |
| `nuget.exe` | nuget.exe 6.0.0, the one `my_BuildAll.cmd` makes the package with. Committed with `git add -f`, because `*.exe` is in `.gitignore`. |

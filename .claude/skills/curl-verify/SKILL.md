---
name: curl-verify
description: Review a pull request of a UiPath curl build the way its reviewer does, and post the result as a comment on it. Takes exactly one argument, the GitHub link of the pull request (https://github.com/paul-neata-uipath/curl/pull/9). Checks (1) every changed file against the pull request of the previous curl version, explaining what differs, (2) the title and the two commits, (3) the binaries, as step 10 of the build recipe asks - version from the file properties, not linked on MSVCR, side-by-side manifest - each with two different tools. Every check and each of the three parts gets a green, yellow or red mark. **Use when** (1) a curl build pull request has to be reviewed, (2) /curl-build-new-version opened a pull request and it has to be verified, (3) a scheduled task asks for the curl verification. **Example phrases** "curl-verify https://github.com/paul-neata-uipath/curl/pull/9", "verify the curl PR", "review the curl build pull request"
model: opus
---

Review a pull request of a UiPath curl build and post what was checked, and what was found, as a comment on it.

Argument: exactly one, the GitHub link of the pull request, like `https://github.com/paul-neata-uipath/curl/pull/9`. With no argument, or more than one, stop and say what is needed.

Runs on Windows. On Linux it does everything except the verification of the binaries (part 3), which needs Windows tools.

The skill changes nothing in the pull request, except the comment it posts. In the local clone it checks out the `uipath_skills` branch, and fetches the commits of the two pull requests and the release tags.

## 0. Go to the skills branch

The scripts of this skill are only on the `uipath_skills` branch, and `/curl-build-new-version` leaves the clone on the revision branch (`my_curl-8_23_0_1`). So first, with the Bash tool, from the repository root:

```bash
git checkout uipath_skills
```

Do it always, also when the clone is already on that branch (the command then does nothing). If git refuses because of changes that are not committed, stop and show its message: do not stash, reset or throw anything away. The pull request is read from GitHub and from git, not from the working tree, so the branch that is checked out does not change what is verified.

The clone stays on `uipath_skills` when the skill is done.

## 1. Collect the facts

Run with the Bash tool (Git Bash on Windows), from the repository root:

```bash
bash .claude/skills/curl-verify/collect-pr-facts.sh <the pull request link>
```

It finds the previous pull request (the one merged before this one: for a new curl version, the pull request of the previous version), and prints:

- the two pull requests, the `HEAD COMMIT` and the `PACKAGE VERSION` of this one
- part 1: a `FILE:` block for each changed file, with `OK`, `WARN` or `ERROR` in front of each check, a `DIFF` where the file differs from the previous pull request, and a `STATUS:` line for the file. `Compiled/curl/` is one block for the whole folder
- part 2: the checks of the title and the commits
- a `SECTION 1:` and a `SECTION 2:` line with the worst status of the part, and a last line `RESULT: COLLECTED`

If the last line is `RESULT: ERROR`, report the reason and stop: post nothing.

## 2. Verify the binaries

Take the `Compiled/` folder of the `HEAD COMMIT` out of git, into a new folder outside the repository (the session scratchpad, or `mktemp -d`), and verify it:

```bash
git archive <HEAD COMMIT> Compiled | tar -x -C <folder>
powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w .claude/skills/curl-build-new-version/verify-binaries.ps1)" -CompiledDir "$(cygpath -w <folder>/Compiled)" -Version <PACKAGE VERSION>
```

It does the three checks of step 10 of the recipe on `libcurl_x64.dll` and `libcurl_x86.dll`, each with two tools, and prints `PASS`, `FAIL` or `SKIP` (the tool is not on this machine) for each:

| Check of step 10 | Line | The two tools |
|------------------|------|---------------|
| The version from the file properties | `version` | `FileVersionInfo`, `Explorer properties` |
| Not linked on MSVCR | `runtime` | `dumpbin /imports`, `PE import table` |
| The side-by-side manifest: a single `RT_MANIFEST` with ID 2, with the name, the version and the architecture | `manifest` | `resource API`, `mt.exe` |

Each check is a cross-check: two tools that do not depend on each other, on each of the two binaries, so 12 `PASS` lines when all is well.

After the checks it prints one `COMMAND:` line for each check and tool: the command that repeats that check by hand, with the full path of `dumpbin.exe` and `mt.exe` of this machine, and `<dll>` in place of the binary. Two of the six tools are code of the script itself, not a command, and their line says what the script does.

Delete the folder afterwards. This part needs Windows. On another system do not run it, and give each of the three checks, and part 3, a yellow mark with "not checked: it needs a Windows machine".

## 3. Write the comment

The marks: ✅ for `OK` or `PASS`, ⚠️ for `WARN`, ❌ for `ERROR` or `FAIL`. A part has the worst mark of its items, and the comment has the worst mark of its three parts.

- **Part 1** has one item for each `FILE:` block, with the mark of its `STATUS:` line.
- **Part 2** has one item for each check of the script.
- **Part 3** has three items, the three checks of the table above. ✅ when both tools passed for both binaries. ⚠️ when a tool was skipped and the other one passed. ❌ when anything failed. A `FAIL` of a `file` line (a file missing from `Compiled/`) is a fourth, ❌ item.

  Under each of the three items, put its two cross-checks as two sub-items, "Check 1" and "Check 2": the tool, the command used, and what it found for each binary. Take the command from the `COMMAND:` line of that check and tool, whole, in a code span, with its paths as they are. For a tool that has no external command, say what the script does, as its `COMMAND:` line has it. For a skipped tool, say it was not run and why. Start part 3 with one line that says each check was done with two independent tools on both binaries.

You may make a mark worse than the script's when what you read in a `DIFF` is a real problem, and say why. Never make one better.

**Explain, do not copy.** The reader has not seen the script's output. For every item that is not ✅, and for every `DIFF`, say in plain words what differs from the previous pull request and what it means for the build, in one or two sentences. Look at the two files with `git show <commit>:<path>` when the `DIFF` is not enough to understand it. An item that is ✅ takes one short line.

Say these explicitly, each on the item of its file, also when all is well:

| File | Say |
|------|-----|
| `.claude/settings.local.json` | Which tools (the entries of `permissions.allow`) were added, removed or changed, or that none was. |
| `include/curl/curlver.h` | The line the UiPath patch is at, and the line it is at in the previous pull request. |
| `lib/libcurl.rc` | That it has two changes and their lines: the one that only adds `LIBCURL_VERSION_SUB_PATCH`, and the manifest, from its first line to the end of the file. |
| `CMakeLists.txt` | That it has a single change, and its line. |
| `my_BuildAll.cmd`, `my_build_curl.cmd` | Whether the build scripts are exactly the ones of the previous version, apart from the version number, and what differs if not. A change from `-T v143` (the previous pull request) to `-T v145` is expected, not a problem. |
| `(the build toolset, from my_build_curl.cmd)` | An item of its own, named "Build toolset", with its own mark: the generator and the toolset both `cmake` commands have. They must be `-G "Visual Studio 18 2026" -T v145`: Visual Studio 2026 with the v145 toolset, the same as the latest Driver. Anything else is ❌. |
| `UiPath.Curl.nuspec` | Whether it is identical apart from the version. |
| `UiPathConfig.cmake` | Whether it is identical. |
| `Compiled/curl/` | Only the names of the headers that were added, removed, modified, and how many stayed intact. No differences inside them. |
| The packages `Compiled/UiPath.Curl.<version>.*` and the binaries | That they are the equivalents of the previous version's files. One item for all of them is enough when all are ✅. |
| New files, and files the previous pull request changed and this one does not | Name each one and say what it is. |

Use this shape, in Markdown:

```markdown
## <mark> curl-verify: curl <PACKAGE VERSION>

Automatic review by the `/curl-verify` skill. Compared with the previous pull request, #<number> (curl <its package version>).

### <mark> 1. Changed files
- <mark> `<path>`: <what was found>
- ...

### <mark> 2. Title and commits
- <mark> <check>
- ...

### <mark> 3. Binaries (step 10 of the recipe)

Each check was done with two independent tools, on `libcurl_x64.dll` and `libcurl_x86.dll`. In the commands, `<dll>` is one of the two.

- <mark> Version from the file properties: <what was found>
  - Check 1, <tool>: `<command>`. Found: <result for each binary>
  - Check 2, <tool>: `<command>`. Found: <result for each binary>
- <mark> Not linked on MSVCR: <what was found, and the imported DLLs>
  - Check 1, <tool>: `<command>`. Found: <result for each binary>
  - Check 2, <tool>: <what the script does>. Found: <result for each binary>
- <mark> Side-by-side manifest: <what was found>
  - Check 1, <tool>: <what the script does>. Found: <result for each binary>
  - Check 2, <tool>: `<command>`. Found: <result for each binary>
```

After it, add the attribution lines your session asks for at the end of a pull request description, if any.

## 4. Post the comment

Write the comment to a file in the folder outside the repository, and post it:

```bash
gh pr comment <the pull request link> --body-file <file>
```

`gh` prints the link of the comment.

## Report

Lead with the overall mark and the link of the comment. Then the marks of the three parts, and, in a line each, the items that are not ✅. If the comment could not be posted, say so and give the comment in the answer. If step 0 changed the branch, say in the last line which branch the clone was on and that it is now on `uipath_skills`.

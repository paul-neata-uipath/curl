Steps & procedure to build & publish libcurl_{x86|x64}.dll binaries to be used in Driver:

1. clone this repo `git clone git@github.com:paul-neata-uipath/curl.git` and you will get only the master branch on this repo. If you have already cloned, then
```
git fetch
git checkout .
git clean -fd .
git checkout master
git pull
```
2. `cd curl`
3. Bring the new code from `https://github.com/curl/curl` an create a local+remote branch from the curl git tag you want ({{CURL_VERSION}}):
```
git remote add upstream git@github.com:curl/curl.git
git fetch upstream
git checkout tags/{{CURL_TAG}}
git checkout -b {{VERSION_BRANCH}}
git push origin --tag
git push --set-upstream origin {{VERSION_BRANCH}}
```
The `{{VERSION_BRANCH}}` branch will keep all the fixes of curl {{CURL_VERSION}} (changes which potentially are more than one). For each fix we will make a separate branch (.2, .3 etc.) and a separate PR.

4. Create a branch ({{REVISION_BRANCH}}) from {{VERSION_BRANCH}} and switch to it. Don't chose .0 for the 4th version number:
`git checkout -b {{REVISION_BRANCH}}`

5. Use Claude Code or manually add UiPath-related build changes from previous PR to this PR. It should be a commit like "Port curl X changes to Y" where X and Y are versions
Currently, these files are:
```
.gitignore
Compiled/curl.targets
UiPath.Curl.nuspec (modify here the version)
include/curl/curlver.h (modify here the version)
lib/libcurl.rc
my_BuildAll.cmd (modify here the version)
my_build_curl.cmd
CMakeLists.txt (modified to include UiPathConfig.cmake)
UiPathConfig.cmake (UiPath-specific CMake configuration)
.claude
```
Note: Starting with curl 8.17.0, the build system changed from winbuild/nmake to CMake. The winbuild folder no longer exists.

6. Some notes to remember:
  - Be sure to have the correct version in the files. Forth version number cannot be 0, so start from 1.
  - Before re-build (if it's the case), delete everything except curl.targets from Compiled forlder.
  - Compiled/curl.targets is used by the UiPath Driver build
  - Changing version is done by hand in 'include/curl/curlver.h', 'my_BuildAll.cmd', 'lib/libcurl.rc' and 'UiPath.Curl.nuspec'
  - CMake notes:
    - UiPathConfig.cmake contains UiPath-specific settings (MACHINE, P_ARCH definitions, PDB generation, custom library naming)
    - Linker-generated manifest is disabled via /MANIFEST:NO in UiPathConfig.cmake (we use our own manifest embedded in libcurl.rc)
    - The build must be done with Visual Studio 2026 with the v145 toolset, the same as the latest Driver (`<PlatformToolset>v145</PlatformToolset>` in `Common/DriverCppToolset.props` on the Driver develop branch). my_build_curl.cmd uses CMake with the Visual Studio 18 2026 generator and the `-T v145` toolset. The build machine needs VS 2026 with the v145 toolset installed (VC\Tools\MSVC\14.5x). Up to 8.22.0.1 the build was done with the v143 toolset (the one of VS 2022).

7. Commit everything on git: `git add . && git commit -m "Port curl X changes to Y"`

8. Open cmd in curl root folder and build to obtain binaries and nupkg: `my_BuildAll.cmd`

9. Assuming build was OK, commit everything from Compiled folder in order to be sure we have stored somewhere the nupkg, pdbs, include files etc.: `git add . && git commit -m "Added compiled stuff to git"` . The list of files to be added should something like
```
Compiled/UiPath.Curl.{{PACKAGE_VERSION}}.nupkg
Compiled/UiPath.Curl.{{PACKAGE_VERSION}}.symbols.nupkg
Compiled/curl/
Compiled/libcurl_x64.dll
Compiled/libcurl_x64.lib
Compiled/libcurl_x64.pdb
Compiled/libcurl_x86.dll
Compiled/libcurl_x86.lib
Compiled/libcurl_x86.pdb
```

10. Verify curl binaries are OK:
- check their version from file properties
- check the binaries are not linked on MSVCR.
For this use a command like
`"{{DUMPBIN}}" /imports libcurl_x64.dll | findstr /li .dll` can be used for libcurl_x64.dll and libcurl_x86.dll to check if a binary is linked on MSVCRT:
```
Dump of file libcurl_x64.dll
    WS2_32.dll
    WLDAP32.dll
    ADVAPI32.dll
    CRYPT32.dll
    Normaliz.dll
    bcrypt.dll
    KERNEL32.dll
```
- check libcurl_{x86|x64}.dll have correct SxS manifest information, you can drag-and-drop the dll in Visual Studio and you should find the xml in `RT_MANIFEST`, in the *single* resource with ID 2:
```
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
	<assemblyIdentity name="libcurl_x64" version="{{PACKAGE_VERSION}}" type="win32" processorArchitecture="ia64"/>
	<file name="libcurl_x64.dll"/>
</assembly>
```
Version from manifest should be equal with the version of the file libcurl_{x86|64}.dll

11. Push git branch `git push --set-upstream origin {{REVISION_BRANCH}}` and create a PR to merge from paul-neata-uipath/curl/{{PACKAGE_VERSION}} into paul-neata-uipath/curl/{{CURL_VERSION}}

The PR will be merged after the testing on Driver is done. For future fixes on the same curl version you should create a new branch from {{VERSION_BRANCH}} by incrementing the version with one unit: {{NEXT_REVISION_BRANCH}}, make the changes, commit the changes and then continue from step 8.

12. Publish curl nupkg onto UiPath-Internal nuget feed (https://uipath.pkgs.visualstudio.com/Public.Feeds/_packaging/UiPath-Internal/nuget/v3/index.json). You cannot overwrite a nupkg with the same versions. If errors occur then you should increment the 4th version number and redo steps from step 7 and then re-publish. The package will be grabbed from UiPath-Internal feed by the Driver build system and the curl binaries will be embodied into UiPath.nupkg. For publish:
- `c:\src\driver\.nuget\NuGet.exe push UiPath.Curl.{{PACKAGE_VERSION}}.nupkg -Source https://uipath.pkgs.visualstudio.com/Public.Feeds/_packaging/UiPath-Internal/nuget/v3/index.json -ApiKey AzureDevOps`  ('-ApiKey AzureDevOps' is just a trick)
- go to https://uipath.visualstudio.com/Public.Feeds/_artifacts/feed/UiPath-Internal , search for UiPath.Curl and see there it's the correct version

13. Create a PR for updating curl on Driver and *test the driver*. There are 3 categories of files to change: .vcxproj files, packages.config files and .sxs.manifest files. See a sample Driver PR:  (link to be added when the Driver PR is created). Test the Driver.

14. Merge PR of branch {{REVISION_BRANCH}} into {{VERSION_BRANCH}}. Future fixes on the same version (if it will be needed) will be done by branching from the updated {{VERSION_BRANCH}} and creating a new PR.

See previous PR that did this: {{PREVIOUS_PR}}

---

How to do this automatically, with AI (Claude Code). The skills are on the `uipath_skills` branch of this repo (`git checkout uipath_skills`), except the last one:

- A) `/curl-check-new-version` tells if the official curl has a newer version than the last one built here, and how far the work on that last one is. Runs on Windows and on Linux.
- B) `/curl-build-new-version` does steps 1 to 11 for the new version and opens a PR like this one. Runs on Windows only: it needs Visual Studio.
- C) `/curl-verify <PR link>` reviews the PR (the changed files against the previous PR, the title and the commits, the binaries of step 10) and posts the result as a comment on it. Runs on Windows. On Linux it does not check the binaries, only the rest.
- D) `/curl-update-in-driver <PR link>` takes the link of this PR. It publishes the curl nupkg if it is not on the feed yet (step 12) and opens a draft PR in Driver for each branch the user chooses (step 13). This skill is not in this repo: it is in a folder on Paul Neata's local machine, where the user runs it. Runs on Windows.

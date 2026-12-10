@echo off
rem
rem Script for building cul Driver dependency curl repo
rem At the end files are copied in Compiled folder, then nuget.exe is invoked for creating a .nupkg
rem Please commit all the files and also the nuget package.
rem
rem

rem set NUGET_EXE=c:\src\driver\.nuget\nuget.exe
rem nuget.exe is the one committed on the uipath_skills branch of this repository (.claude\skills\curl-build-new-version\nuget.exe); /curl-build-new-version puts it here for the build
set NUGET_EXE="%~dp0.claude\skills\curl-build-new-version\nuget.exe"
set CRT_VERSION=8.24.0.1

cls
pushd %~dp0


call my_build_curl.cmd || ( call :inform_about "curl" & exit /b 1 )
rem add other script invokes here

echo Creating nuget package

%NUGET_EXE% pack -Version %CRT_VERSION% -Symbols -NoPackageAnalysis -OutputDirectory Compiled UiPath.Curl.nuspec -Prop OutputPath=Compiled\  || ( call :inform_about "nuget package" & exit /b 1 )

echo.
echo.
echo All dependencies built, "git commit -a Compile" by yourself.
popd
exit /b 0

:inform_about
	SET RET=%ERRORLEVEL%
	echo *** ERROR: cannot build %~1  (error %RET%)
	popd
	GOTO:eof
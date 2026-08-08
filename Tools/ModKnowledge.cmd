@echo off
setlocal

set "ZSF_KB_PYTHON="

if defined ZSF_PYTHON if exist "%ZSF_PYTHON%" set "ZSF_KB_PYTHON=%ZSF_PYTHON%"

if not defined ZSF_KB_PYTHON if exist "%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe" set "ZSF_KB_PYTHON=%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe"

if not defined ZSF_KB_PYTHON (
    for %%P in (python.exe python3.exe) do (
        if not defined ZSF_KB_PYTHON (
            where %%P >nul 2>nul
            if not errorlevel 1 set "ZSF_KB_PYTHON=%%P"
        )
    )
)

if not defined ZSF_KB_PYTHON (
    echo ERROR SQLite FTS5 Python runtime not found. Set ZSF_PYTHON to python.exe. 1>&2
    exit /b 2
)

"%ZSF_KB_PYTHON%" "%~dp0mod_knowledge.py" %*
exit /b %ERRORLEVEL%

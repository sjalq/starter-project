#!/usr/bin/env pwsh
# Delegates to compile.js so there is a single build definition.
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
node compile.js
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

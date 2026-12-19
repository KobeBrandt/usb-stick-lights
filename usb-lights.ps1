# Light show on the activity LEDs of four USB sticks.
# Opens the desktop window; use -Terminal for the text menu.
param([switch]$Terminal)
$ErrorActionPreference = 'Stop'

$ProjectRoot = $PSScriptRoot
$Library = Join-Path $ProjectRoot 'lib'

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
if (-not ('StickLight' -as [type])) {
    Add-Type -Path (Get-ChildItem $Library -Filter '*.cs').FullName
}
. (Join-Path $Library 'Sticks.ps1')
. (Join-Path $Library 'Effects.ps1')
. (Join-Path $Library 'Terminal.ps1')
. (Join-Path $Library 'Window.ps1')

# Dot-sourcing loads the functions without starting anything.
if ($MyInvocation.InvocationName -ne '.') {
    if ($Terminal) { Start-Terminal } else { Start-Window }
}

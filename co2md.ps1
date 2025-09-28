<#!
.SYNOPSIS
Generates a Markdown archive of a source tree with optional comment stripping and minification.

.DESCRIPTION
co2md.ps1 mirrors the behaviour of the Bash-based co2md.sh utility. It traverses a project tree,
filters files by include/exclude patterns, optionally strips comments/docstrings, performs light
minification, and renders each file into a fenced Markdown section.

.PARAMETER OutputPath
Markdown file to write. Defaults to code.md.

.PARAMETER Root
Root directory to scan. Defaults to the current working directory.

.PARAMETER DryRun
Emit the list of files that would be processed without writing output.

.PARAMETER RemoveComments
Strip supported single-line and block comments.

.PARAMETER RemoveDocstrings
Remove docstrings from Python and PHP sources.

.PARAMETER Minify
Collapse whitespace, trim lines, and compress consecutive blank lines.

.PARAMETER ForceMinify
Apply Minify even if comment/docstring stripping is disabled.

.PARAMETER AddExclude
Append additional exclude patterns.

.PARAMETER SetExclude
Replace the default exclude patterns entirely.

.PARAMETER AddInclude
Append additional include patterns.

.PARAMETER SetInclude
Replace the default include patterns entirely.

.PARAMETER Version
Show version information and exit.

.EXAMPLE
pwsh -File co2md.ps1 -DryRun
Lists the files that would be included without writing output.

.EXAMPLE
pwsh -File co2md.ps1 -Root .. -OutputPath export.md -SetInclude sh,ps1
Exports only shell and PowerShell scripts from the parent directory into export.md.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$OutputPath = "code.md",

    [Parameter(Mandatory = $false)]
    [string]$Root = ".",

    [Parameter(Mandatory = $false)]
    [switch]$DryRun,

    [Parameter(Mandatory = $false)]
    [switch]$RemoveComments,

    [Parameter(Mandatory = $false)]
    [switch]$RemoveDocstrings,

    [Parameter(Mandatory = $false)]
    [switch]$Minify,

    [Parameter(Mandatory = $false)]
    [switch]$ForceMinify,

    [Parameter(Mandatory = $false)]
    [string[]]$AddExclude = @(),

    [Parameter(Mandatory = $false)]
    [string[]]$SetExclude = @(),

    [Parameter(Mandatory = $false)]
    [string[]]$AddInclude = @(),

    [Parameter(Mandatory = $false)]
    [string[]]$SetInclude = @(),

    [Parameter(Mandatory = $false)]
    [switch]$Version,

    [Parameter(Mandatory = $false)]
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Script:ToolVersion = '1.2.0'
$defaultExclude = @(
    'attempt_1',
    'node_modules',
    '.idea',
    'fix.sh',
    'com2md.ps1',
    'package-lock.json',
    'code.md',
    'dist',
    '.git',
    '.svn',
    '.DS_Store',
    'vendor',
    'build',
    'coverage',
    '*.min.*',
    '*.map'
)
$defaultExts = @('php','js','ts','tsx','jsx','css','html','mjml','py','sh','ps1')

function Show-Help {
    Write-Output "co2md.ps1 $Script:ToolVersion"
    Write-Output "Usage: pwsh -File co2md.ps1 [parameters]"
    Write-Output ''
    Write-Output 'Parameters:'
    Write-Output '  -OutputPath <path>        Markdown output file (default: code.md)'
    Write-Output '  -Root <path>              Root directory to scan (default: current working directory)'
    Write-Output '  -DryRun                   List files only'
    Write-Output '  -RemoveComments           Strip supported comments'
    Write-Output '  -RemoveDocstrings         Strip Python/PHP docstrings'
    Write-Output '  -Minify                   Minify whitespace'
    Write-Output '  -ForceMinify              Force minify even without removal flags'
    Write-Output '  -AddExclude <patterns>    Append exclude patterns'
    Write-Output '  -SetExclude <patterns>    Replace default exclude patterns'
    Write-Output '  -AddInclude <patterns>    Append include patterns'
    Write-Output '  -SetInclude <patterns>    Replace default include patterns'
    Write-Output '  -Version                  Display version information'
    Write-Output '  -Help                     Display this help information'
}

if ($Help.IsPresent) {
    Show-Help
    return
}

if ($Version.IsPresent) {
    Write-Output "co2md $Script:ToolVersion"
    return
}

function Normalize-List {
    param([string[]]$Items)
    return $Items | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() } | Select-Object -Unique
}

function Resolve-AbsolutePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return (Get-Location).ProviderPath
    }
    try {
        return (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    }
    catch {
        $combined = [System.IO.Path]::Combine((Get-Location).ProviderPath, $Path)
        return [System.IO.Path]::GetFullPath($combined)
    }
}

function Test-IsBinary {
    param([string]$Path)
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    }
    catch {
        return $true
    }
    try {
        $buffer = New-Object byte[] 4096
        $bytesRead = $stream.Read($buffer, 0, $buffer.Length)
        for ($i = 0; $i -lt $bytesRead; $i++) {
            if ($buffer[$i] -eq 0) {
                return $true
            }
        }
        return $false
    }
    finally {
        $stream.Dispose()
    }
}

function Get-LanguageTag {
    param([string]$Path)
    switch ([System.IO.Path]::GetExtension($Path).ToLowerInvariant()) {
        '.php'  { 'php'; break }
        '.js'   { 'javascript'; break }
        '.ts'   { 'ts'; break }
        '.tsx'  { 'tsx'; break }
        '.jsx'  { 'jsx'; break }
        '.css'  { 'css'; break }
        '.html' { 'html'; break }
        '.mjml' { 'xml'; break }
        '.py'   { 'python'; break }
        '.sh'   { 'bash'; break }
        '.ps1'  { 'powershell'; break }
        default { '' }
    }
}

function Test-PatternMatch {
    param(
        [string]$Value,
        [string]$Pattern
    )
    if ([string]::IsNullOrWhiteSpace($Pattern)) { return $false }
    if ($Pattern -like '*[*?]*') {
        return $Value -like $Pattern
    }
    if ($Value -like "*$Pattern*") { return $true }
    return ($Value -eq $Pattern)
}

function Test-Excluded {
    param(
        [string]$RelativePath,
        [string[]]$Patterns
    )
    $leaf = [System.IO.Path]::GetFileName($RelativePath)
    foreach ($pattern in $Patterns) {
        if (Test-PatternMatch -Value $RelativePath -Pattern $pattern) { return $true }
        if (Test-PatternMatch -Value $leaf -Pattern $pattern) { return $true }
    }
    return $false
}

function Test-Included {
    param(
        [string]$RelativePath,
        [string[]]$Patterns,
        [string[]]$DefaultExts
    )
    if ($Patterns.Count -gt 0) {
        foreach ($pattern in $Patterns) {
            if (Test-PatternMatch -Value $RelativePath -Pattern $pattern) { return $true }
        }
        return $false
    }
    $ext = [System.IO.Path]::GetExtension($RelativePath).TrimStart('.').ToLowerInvariant()
    return $DefaultExts -contains $ext
}

function Get-RelativePath {
    param(
        [string]$BasePath,
        [string]$TargetPath
    )
    $baseNormalized = $BasePath.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $baseUri = New-Object System.Uri($baseNormalized + [System.IO.Path]::DirectorySeparatorChar)
    $targetUri = New-Object System.Uri($TargetPath)
    $relativeUri = $baseUri.MakeRelativeUri($targetUri)
    $relativePath = [System.Uri]::UnescapeDataString($relativeUri.ToString())
    return $relativePath.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
}

function Process-Content {
    param(
        [string]$Content,
        [string]$RelativePath,
        [switch]$RemoveComments,
        [switch]$RemoveDocstrings,
        [switch]$Minify,
        [switch]$ForceMinify
    )

    $ext = [System.IO.Path]::GetExtension($RelativePath).TrimStart('.').ToLowerInvariant()

    if ($RemoveComments.IsPresent) {
        if ($ext -in @('js','ts','tsx','jsx')) {
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*//.*$', '')
            $Content = [regex]::Replace($Content, '/\*[\s\S]*?\*/', '', 'Singleline')
        }
        elseif ($ext -eq 'css') {
            $Content = [regex]::Replace($Content, '/\*[\s\S]*?\*/', '', 'Singleline')
        }
        elseif ($ext -in @('html','mjml')) {
            $Content = [regex]::Replace($Content, '<!--[\s\S]*?-->', '', 'Singleline')
        }
        elseif ($ext -eq 'php') {
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*//.*$', '')
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*#.*$', '')
        }
        elseif ($ext -eq 'py') {
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*#.*$', '')
        }
        elseif ($ext -eq 'sh') {
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*#.*$', '')
        }
        elseif ($ext -eq 'ps1') {
            $Content = [regex]::Replace($Content, '(?m)^[ \t]*#.*$', '')
            $Content = [regex]::Replace($Content, '<#[\s\S]*?#>', '', 'Singleline')
        }
    }

    if ($RemoveDocstrings.IsPresent) {
        if ($ext -eq 'php') {
            $Content = [regex]::Replace($Content, '/\*[\s\S]*?\*/', '', 'Singleline')
        }
        elseif ($ext -eq 'py') {
            $pyDocPattern = @'
("""|''')[\s\S]*?\1
'@
            $Content = [regex]::Replace($Content, $pyDocPattern, '', 'Singleline')
        }
    }

    if ($Minify.IsPresent -or $ForceMinify.IsPresent) {
        $Content = [regex]::Replace($Content, '[\t ]+', ' ')
        $Content = [regex]::Replace($Content, '^[ \t]+|[ \t]+$', '', [System.Text.RegularExpressions.RegexOptions]::Multiline)
        $Content = [regex]::Replace($Content, '(\r?\n){3,}', "`n`n")
    }

    return $Content
}

$excludePatterns = if ($SetExclude.Count -gt 0) { $SetExclude } else { $defaultExclude }
if ($AddExclude.Count -gt 0) {
    $excludePatterns += $AddExclude
}
$excludePatterns = Normalize-List -Items $excludePatterns

$includePatterns = @()
if ($SetInclude.Count -gt 0) {
    $includePatterns += $SetInclude
}
if ($AddInclude.Count -gt 0) {
    $includePatterns += $AddInclude
}
$includePatterns = Normalize-List -Items $includePatterns

$rootPath = Resolve-AbsolutePath -Path $Root
if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) {
    throw "Root directory '$Root' not found"
}

try {
    $rootFullName = (Get-Item -LiteralPath $rootPath).FullName
}
catch {
    throw "Unable to access root directory '$rootPath'"
}

$outputFullPath = [System.IO.Path]::GetFullPath((Join-Path -Path (Get-Location) -ChildPath $OutputPath))
$outputDir = [System.IO.Path]::GetDirectoryName($outputFullPath)
if ([string]::IsNullOrWhiteSpace($outputDir)) {
    $outputDir = $rootFullName
}
if (-not (Test-Path -LiteralPath $outputDir)) {
    [System.IO.Directory]::CreateDirectory($outputDir) | Out-Null
}

$files = Get-ChildItem -LiteralPath $rootFullName -Recurse -File -Force -ErrorAction SilentlyContinue

$total = 0
$selected = @()
foreach ($file in $files) {
    $relative = Get-RelativePath -BasePath $rootFullName -TargetPath $file.FullName
    if ([string]::IsNullOrWhiteSpace($relative)) { continue }
    if ([System.IO.Path]::GetFullPath($file.FullName) -eq $outputFullPath) { continue }
    if (Test-Excluded -RelativePath $relative -Patterns $excludePatterns) { continue }
    if (-not (Test-Included -RelativePath $relative -Patterns $includePatterns -DefaultExts $defaultExts)) { continue }
    if (Test-IsBinary -Path $file.FullName) { continue }
    $selected += [PSCustomObject]@{ FullName = $file.FullName; Relative = $relative }
}

$total = $selected.Count
$index = 0

if ($DryRun.IsPresent) {
    foreach ($entry in $selected) {
        $index++
        Write-Host ("[{0}/{1}] {2}" -f $index, $total, $entry.Relative)
    }
    Write-Host ("Would write {0} file(s) to {1}" -f $total, $outputFullPath)
    return
}

$tmpName = [System.IO.Path]::Combine($outputDir, ('co2md.{0}.tmp' -f ([System.IO.Path]::GetRandomFileName())))
$encoding = New-Object System.Text.UTF8Encoding($false)
$writer = [System.IO.StreamWriter]::new($tmpName, $false, $encoding)
try {
    foreach ($entry in $selected) {
        $index++
        Write-Host ("[{0}/{1}] {2}" -f $index, $total, $entry.Relative)
        $content = [System.IO.File]::ReadAllText($entry.FullName)
        $processed = Process-Content -Content $content -RelativePath $entry.Relative -RemoveComments:$RemoveComments -RemoveDocstrings:$RemoveDocstrings -Minify:$Minify -ForceMinify:$ForceMinify
        $lang = Get-LanguageTag -Path $entry.Relative
        $writer.WriteLine('# {0}' -f $entry.Relative)
        if ([string]::IsNullOrWhiteSpace($lang)) {
            $writer.WriteLine('```')
        }
        else {
            $writer.WriteLine('```{0}' -f $lang)
        }
        $writer.Write($processed)
        if (-not $processed.EndsWith("`n")) {
            $writer.WriteLine()
        }
        $writer.WriteLine('```')
        $writer.WriteLine()
    }
}
finally {
    $writer.Dispose()
}
Move-Item -Path $tmpName -Destination $outputFullPath -Force
Write-Host ("Wrote {0} file(s) to {1}" -f $total, $outputFullPath)

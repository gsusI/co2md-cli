function Invoke-ConvertToMarkdown {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        [string[]]$ExcludePatterns = @('attempt_1', 'node_modules', '.idea', 'node_modules', 'attempt_1', 'fix.sh', 'com2md.ps1', '.idea', 'package-lock.json', 'code.md', 'dist'),
  
        [Parameter(Mandatory = $false)]
        [string[]]$IncludePatterns = @(),
  
        [Parameter(Mandatory = $false)]
        [string[]]$AddExcludePatterns = @(),
  
        [Parameter(Mandatory = $false)]
        [string[]]$AddIncludePatterns = @(),
  
        [Parameter(Mandatory = $false)]
        [switch]$Minify = $false,
  
        [Parameter(Mandatory = $false)]
        [switch]$ForceMinify = $false,
  
        [Parameter(Mandatory = $false)]
        [switch]$DryRun = $false,
  
        [Parameter(Mandatory = $false)]
        [switch]$RemoveComments = $false,
  
        [Parameter(Mandatory = $false)]
        [switch]$RemoveDocstrings = $false,
  
        [Parameter(Mandatory = $false)]
        [string]$OutputPath = 'code.md'
    )
  

    $currentPath = (Get-Location).Path
  
    # Merge patterns only when specific patterns are added
    if ($AddExcludePatterns.Count -gt 0) {
        $ExcludePatterns += $AddExcludePatterns
        Write-Verbose "AddExcludePatterns are provided. Merging with ExcludePatterns"
    }

    if ($AddIncludePatterns.Count -gt 0) {
        $IncludePatterns += $AddIncludePatterns
        Write-Verbose "AddIncludePatterns are provided. Merging with IncludePatterns"
    }
  
    # Build the regex
    $exclude_patterns = if ($ExcludePatterns.Count -eq 0) { ".*" } else { "^.*(" + (($ExcludePatterns | ForEach-Object { [regex]::escape($_) }) -join "|") + ").*$" }
    Write-Verbose "Exclude Patterns Regex: $exclude_patterns"
  
    $include_patterns = if ($IncludePatterns.Count -eq 0) { ".*" } else { "^.*(" + (($IncludePatterns | ForEach-Object { [regex]::escape($_) }) -join "|") + ").*$" }
    Write-Verbose "Include Patterns Regex: $include_patterns"
  
    # Find files to convert based on IncludePatterns
    $filesToConvert = Get-ChildItem -Path . -Recurse -File -Force | Where-Object { $_.FullName -match $include_patterns -and $_.FullName -notmatch $exclude_patterns }
    Write-Verbose "Found $($filesToConvert.Count) files to convert"

    $totalFiles = $filesToConvert.Count
    $processedFiles = 0

    $filesToConvert | ForEach-Object {
        $processedFiles++
        Write-Progress -Activity "Processing files" -Status "Processing file $processedFiles out of $totalFiles" -PercentComplete (($processedFiles / $totalFiles) * 100)
    
        $relativePath = $_.FullName.Replace($currentPath + '\', '')
        # getting content
        Write-Verbose "Reading content of $relativePath"
        
        # Print out the full file path for debugging
        Write-Host "Attempting to read file at path: $($_.FullName)"
        
        try {
            # Escape square brackets in file name
            $escapedFileName = $_.FullName -replace '\[', '`[' -replace '\]', '`]'
            $content = Get-Content $escapedFileName -Raw
        }
        catch {
            Write-Host "Error reading file at path: $($_.FullName)"
            throw $_
        }
  
        if ($Minify.IsPresent -or $RemoveComments.IsPresent -or $RemoveDocstrings.IsPresent) {
            $fileExtension = $_.Extension
  
            if ($fileExtension -match '\.js|\.ts|\.tsx|\.jsx') {
                if ($RemoveComments.IsPresent) {
                    $content = $content -replace '//.*$', '' -replace '/\*.*?\*/', ''
                }
                if ($Minify.IsPresent) {
                    $content = $content -replace '\s+', ' '
                }
            }
            elseif ($fileExtension -eq '.css' -or $fileExtension -eq '.html' -or $fileExtension -eq '.mjml') {
                if ($RemoveComments.IsPresent) {
                    $content = $content -replace '/\*.*?\*/', '' -replace '<!--.*?-->', ''
                }
                if ($Minify.IsPresent) {
                    $content = $content -replace '\s+', ' '
                }
            }
            elseif ($fileExtension -eq '.php') {
                if ($RemoveComments.IsPresent) {
                    # Remove single-line comments
                    $content = $content -replace '//.*', '' -replace '#.*', ''
                }
                if ($RemoveDocstrings.IsPresent) {
                    # Remove PHPDoc comments and multi-line comments
                    $content = [regex]::Replace($content, '/\*\*(.|[\r\n])*?\*/', '')  # Removing docstrings
                    $content = [regex]::Replace($content, '/\*(.|[\r\n])*?\*/', '')  # Removing multi-line comments
                }
                if ($Minify.IsPresent) {
                    $content = $content -replace '\s+', ' '
                }
            }
            elseif ($fileExtension -eq '.py') {
                if ($RemoveComments.IsPresent) {
                    $content = $content -replace '#.*$', '' -replace '""".*?"""', '' -replace "'''.*?'''", ''
                }
                if ($Minify.IsPresent) {
                    $content = $content -replace '\s+', ' '
                }
            }
            elseif ($fileExtension -eq '.sh' -or $fileExtension -eq '.ps1') {
                if ($RemoveComments.IsPresent) {
                    $content = $content -replace '#.*$', '' -replace '<#.*?#>', ''
                }
                if ($Minify.IsPresent) {
                    $content = $content -replace '\s+', ' '
                }
            }
            elseif ($ForceMinify.IsPresent) {
                $content = $content -replace '\s+', ' '
            }
        }
  
        if ($DryRun.IsPresent) {
            Write-Host "Would convert $($_.FullName)" -ForegroundColor Yellow
        }
        else {
            Write-Output "# $($relativePath)"
            Write-Output "``````"
            Write-Output "$($content)"
            Write-Output "``````"
        }
    } | Out-File -FilePath $OutputPath

    Write-Progress -Activity "Processing files" -Completed
}
  
  
Set-Alias 'co2md' 'Invoke-ConvertToMarkdown';
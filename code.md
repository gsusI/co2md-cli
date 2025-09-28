# co2md.sh
```bash
#!/usr/bin/env bash
set -euo pipefail

# co2md.sh — dump source tree to Markdown with optional comment stripping and light minify
# macOS-friendly (BSD find/grep/sed). Requires perl.

# Defaults
OUTPUT_PATH="code.md"
DRY_RUN=0
REMOVE_COMMENTS=0
REMOVE_DOCSTRINGS=0
MINIFY=0
FORCE_MINIFY=0
PERL_AVAILABLE=0
ICONV_AVAILABLE=0
TMP_OUT=""
ICONV_TMP=""
LIST_TMP=""
FIND_CMD=()
EXCLUDES=()
INCLUDES=()
DEFAULTS=()
FIND_ERR=""

# Comma-separated patterns. Globs for names and substrings for paths.
EXCLUDE_PATTERNS="attempt_1,node_modules,.idea,fix.sh,com2md.ps1,package-lock.json,code.md,dist,.git,.svn,.DS_Store,vendor,build,coverage,*.min.*,*.map"
INCLUDE_PATTERNS="" # if empty, include by default extensions below

# If INCLUDE_PATTERNS is empty, allow these extensions:
DEFAULT_EXTS="php,js,ts,tsx,jsx,css,html,mjml,py,sh,ps1"

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}

warn() {
  printf 'Warning: %s\n' "$1" >&2
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || fail "Required command '$1' not found in PATH"
}

require_value() {
  local option="$1"
  local value="${2-}"
  if [[ -z "$value" || "$value" == --* ]]; then
    fail "Option $option expects a value"
  fi
}

trim_whitespace() {
  local str="$1"
  str="${str#"${str%%[![:space:]]*}"}"
  str="${str%"${str##*[![:space:]]}"}"
  printf '%s' "$str"
}

clean_array() {
  local name="$1"
  eval "local -a raw=(\"\${${name}[@]-}\")"
  local -a cleaned=()
  local item trimmed
  for item in "${raw[@]}"; do
    trimmed="$(trim_whitespace "$item")"
    [[ -n "$trimmed" ]] && cleaned+=("$trimmed")
  done
  eval "$name=(\"\${cleaned[@]-}\")"
}

lowercase() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

absolute_path() {
  local target="$1"
  if [[ "$target" == /* ]]; then
    printf '%s\n' "$target"
    return
  fi

  local resolved=""
  if command -v python3 >/dev/null 2>&1; then
    resolved="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$target" 2>/dev/null)"
  fi

  if [[ -z "$resolved" && (( PERL_AVAILABLE )) ]]; then
    resolved="$(perl -MCwd=abs_path -e 'print abs_path(shift) || q()' "$target" 2>/dev/null)"
  fi

  if [[ -n "$resolved" ]]; then
    printf '%s\n' "$resolved"
  else
    printf '%s/%s\n' "$PWD" "${target#./}"
  fi
}

setup_dependencies() {
  require_command find
  if command -v perl >/dev/null 2>&1; then
    PERL_AVAILABLE=1
  fi
  if command -v iconv >/dev/null 2>&1; then
    ICONV_AVAILABLE=1
  fi
  if (( (REMOVE_COMMENTS || REMOVE_DOCSTRINGS || MINIFY || FORCE_MINIFY) && !PERL_AVAILABLE )); then
    fail "perl is required for comment stripping or minification"
  fi
}

ensure_output_path() {
  local target="$1"
  [[ -n "$target" ]] || fail "Output path cannot be empty"
  if [[ -d "$target" ]]; then
    fail "Output path '$target' is a directory"
  fi
  local dir
  dir="$(dirname "$target")"
  [[ -z "$dir" || "$dir" == "." ]] && return
  mkdir -p "$dir" 2>/dev/null || fail "Unable to create directory '$dir'"
}

cleanup() {
  local status=$?
  [[ -n "$TMP_OUT" && -f "$TMP_OUT" ]] && rm -f "$TMP_OUT"
  [[ -n "$ICONV_TMP" && -f "$ICONV_TMP" ]] && rm -f "$ICONV_TMP"
  [[ -n "$LIST_TMP" && -f "$LIST_TMP" ]] && rm -f "$LIST_TMP"
  [[ -n "$FIND_ERR" && -f "$FIND_ERR" ]] && rm -f "$FIND_ERR"
  trap - EXIT INT TERM
  exit $status
}

# Parse args
usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  --output <path>                Markdown output file (default: code.md)
  --dry-run                      List files only
  --remove-comments              Strip single-line and block comments when supported
  --remove-docstrings            Strip PHPDoc and Python triple-quote docstrings
  --minify                       Light minify: collapse spaces and blank lines
  --force-minify                 Apply minify even if no remove flags set
  --exclude <csv>                Extra exclude patterns (comma-separated)
  --include <csv>                Include patterns (comma-separated path substrings or globs)
  --help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      require_value "$1" "${2-}"
      OUTPUT_PATH="$2"
      shift 2
      ;;
    --dry-run) DRY_RUN=1; shift;;
    --remove-comments) REMOVE_COMMENTS=1; shift;;
    --remove-docstrings) REMOVE_DOCSTRINGS=1; shift;;
    --minify) MINIFY=1; shift;;
    --force-minify) FORCE_MINIFY=1; shift;;
    --exclude)
      require_value "$1" "${2-}"
      EXCLUDE_PATTERNS="${EXCLUDE_PATTERNS},${2:-}"
      shift 2
      ;;
    --include)
      require_value "$1" "${2-}"
      INCLUDE_PATTERNS="${INCLUDE_PATTERNS},${2:-}"
      shift 2
      ;;
    --help|-h) usage; exit 0;;
    *) echo "Unknown arg: $1"; usage; exit 2;;
  esac
done

# Normalize CSVs into arrays
IFS=',' read -r -a EXCLUDES <<< "${EXCLUDE_PATTERNS#,}"
INCLUDE_PATTERNS="${INCLUDE_PATTERNS#,}"
IFS=',' read -r -a INCLUDES <<< "$INCLUDE_PATTERNS"
IFS=',' read -r -a DEFAULTS <<< "${DEFAULT_EXTS}"

if [[ -n "$OUTPUT_PATH" ]]; then
  output_rel="${OUTPUT_PATH#./}"
  if [[ "$output_rel" == */* ]]; then
    EXCLUDES+=("$output_rel" "./$output_rel")
  fi
fi

clean_array EXCLUDES
clean_array INCLUDES
clean_array DEFAULTS

for idx in "${!DEFAULTS[@]}"; do
  DEFAULTS[$idx]="$(lowercase "${DEFAULTS[$idx]}")"
done

setup_dependencies

trap 'cleanup' EXIT
trap 'exit 130' INT TERM

is_binary() {
  # Return 0 if binary, 1 if text
  local f="$1"
  [[ -e "$f" ]] || return 0

  if command -v file >/dev/null 2>&1; then
    local mime
    mime=$(LC_ALL=C file -b --mime "$f" 2>/dev/null) || return 0
    [[ "$mime" == *binary* ]] && return 0
    return 1
  fi

  if command -v od >/dev/null 2>&1; then
    if LC_ALL=C od -An -tx1 -N 4096 "$f" 2>/dev/null | grep -Eq '(^|[[:space:]])00([[:space:]]|$)'; then
      return 0
    fi
    return 1
  fi

  if LC_ALL=C grep -q $'\0' "$f" 2>/dev/null; then
    return 0
  fi
  return 1
}

# Build find command: prune known directories, then filter files
build_find() {
  FIND_CMD=(find .)
  local -a prune_terms=()
  local p
  for p in "${EXCLUDES[@]}"; do
    [[ -z "$p" ]] && continue
    if [[ "$p" != *'*'* && "$p" != *'?'* && "$p" != */* ]]; then
      prune_terms+=("$p")
    fi
  done
  prune_terms+=(".git" ".svn")

  if ((${#prune_terms[@]})); then
    FIND_CMD+=( '(' -type d '(' )
    local first=1
    for p in "${prune_terms[@]}"; do
      if (( first )); then
        FIND_CMD+=(-name "$p")
        first=0
      else
        FIND_CMD+=(-o -name "$p")
      fi
    done
    FIND_CMD+=( ')' -prune ')' -o )
  fi

  FIND_CMD+=(-type f -print0)
}

path_excluded() {
  local path="$1"
  local base
  base="$(basename "$path")"
  local pat
  for pat in "${EXCLUDES[@]}"; do
    [[ -z "$pat" ]] && continue
    if [[ "$pat" == *'*'* || "$pat" == *'?'* ]]; then
      [[ "$path" == $pat || "$base" == $pat ]] && return 0
      continue
    fi
    if [[ "$pat" == */* ]]; then
      [[ "$path" == "$pat" || "$path" == *"$pat"* ]] && return 0
      continue
    fi
    if [[ "$base" == "$pat" ]]; then
      return 0
    fi
  done
  return 1
}

path_included() {
  local path="$1"
  local base
  base="$(basename "$path")"

  # If INCLUDE_PATTERNS provided, require any to match as substring or glob
  if [[ -n "$INCLUDE_PATTERNS" ]]; then
    for pat in "${INCLUDES[@]}"; do
      [[ -z "$pat" ]] && continue
      # glob match on basename or substring in full path
      if [[ "$base" == $pat || "$path" == *"$pat"* ]]; then
        return 0
      fi
    done
    return 1
  fi

  # Else default by extension
  local ext="${path##*.}"
  ext="$(lowercase "$ext")"
  for e in "${DEFAULTS[@]}"; do
    if [[ "$ext" == "$e" ]]; then return 0; fi
  done
  return 1
}

lang_tag() {
  case "$1" in
    *.php)  echo "php" ;;
    *.js)   echo "javascript" ;;
    *.ts)   echo "ts" ;;
    *.tsx)  echo "tsx" ;;
    *.jsx)  echo "jsx" ;;
    *.css)  echo "css" ;;
    *.html) echo "html" ;;
    *.mjml) echo "xml" ;;
    *.py)   echo "python" ;;
    *.sh)   echo "bash" ;;
    *.ps1)  echo "powershell" ;;
    *)      echo "" ;;
  esac
}

process_content() {
  # stdin -> stdout
  local file="$1"
  local ext="${file##*.}"
  local content
  content="$(cat)"

  # Comment/docstring stripping via perl (slurp mode)
  if (( REMOVE_COMMENTS )); then
    case "$ext" in
      js|ts|tsx|jsx)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{(?m)^[ \t]*//.*$}{}g; s{/\*[\s\S]*?\*/}{}g')"
        ;;
      css)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{/\*[\s\S]*?\*/}{}g')"
        ;;
      html|mjml)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{<!--[\s\S]*?-->}{}g')"
        ;;
      php)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{(?m)^[ \t]*//.*$}{}g; s{(?m)^[ \t]*#.*$}{}g')"
        ;;
      py)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{(?m)^[ \t]*#.*$}{}g')"
        ;;
      sh)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{(?m)^[ \t]*#.*$}{}g')"
        ;;
      ps1)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{(?m)^[ \t]*#.*$}{}g; s{<#[\s\S]*?#>}{}g')"
        ;;
    esac
  fi

  if (( REMOVE_DOCSTRINGS )); then
    case "$ext" in
      php)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{/\*[\s\S]*?\*/}{}g')" # removes /** ... */ and /* ... */
        ;;
      py)
        content="$(printf '%s' "$content" | perl -0777 -pe 's{("""|'"'"'')[\s\S]*?\1}{}g')"
        ;;
    esac
  fi

  if (( MINIFY || FORCE_MINIFY )); then
    # Light minify: collapse horizontal spaces, trim lines, compress blank runs
    content="$(printf '%s' "$content" \
      | perl -0777 -pe 's/[ \t]+/ /g; s/^[ \t]+|[ \t]+$//mg; s/\R{3,}/\n\n/g')"
  fi

  printf '%s' "$content"
}

# Build file list
build_find

LIST_TMP="$(mktemp "${TMPDIR:-/tmp}/co2md.list.XXXXXX")" || fail "Unable to create temporary file list"
FIND_ERR="$(mktemp "${TMPDIR:-/tmp}/co2md.finderr.XXXXXX")" || fail "Unable to create find stderr buffer"
if ! "${FIND_CMD[@]}" > "$LIST_TMP" 2> "$FIND_ERR"; then
  [[ -s "$FIND_ERR" ]] && cat "$FIND_ERR" >&2
  fail "File discovery via find failed"
fi
[[ -s "$FIND_ERR" ]] && cat "$FIND_ERR" >&2
rm -f "$FIND_ERR"
FIND_ERR=""

declare -a SELECTED=()
OUTPUT_ABS="$(absolute_path "$OUTPUT_PATH")"
while IFS= read -r -d '' f; do
  [[ -L "$f" ]] && continue
  rel="${f#./}"
  [[ -n "$rel" ]] || rel="$f"
  [[ "$PWD/$rel" == "$OUTPUT_ABS" ]] && continue
  if path_excluded "$rel"; then
    continue
  fi
  if ! path_included "$rel"; then
    continue
  fi
  if is_binary "$f"; then
    continue
  fi
  SELECTED+=("$rel")
done < "$LIST_TMP"
rm -f "$LIST_TMP"
LIST_TMP=""

total=${#SELECTED[@]}
idx=0

if (( ! DRY_RUN )); then
  ensure_output_path "$OUTPUT_PATH"
  outdir="$(dirname "$OUTPUT_PATH")"
  if [[ "$outdir" == "." ]]; then
    outdir="$PWD"
  elif [[ "$outdir" != /* ]]; then
    outdir="$PWD/$outdir"
  fi
  TMP_OUT="$(mktemp "$outdir/co2md.out.XXXXXX")" || fail "Unable to create temporary output file"
fi

for rel in "${SELECTED[@]}"; do
  idx=$((idx + 1))
  printf '[%d/%d] %s\n' "$idx" "$total" "$rel" >&2
  if (( DRY_RUN )); then
    continue
  fi
  lang="$(lang_tag "$rel")"
  {
    printf '# %s\n' "$rel"
    if [[ -n "$lang" ]]; then
      printf '```%s\n' "$lang"
    else
      printf '```\n'
    fi
    process_content "$rel" < "$rel"
    printf '\n```\n\n'
  } >> "$TMP_OUT"
done

if (( DRY_RUN )); then
  printf 'Would write %d files to %s\n' "$total" "$OUTPUT_PATH" >&2
  exit 0
fi

if (( ICONV_AVAILABLE )); then
  ICONV_TMP="$(mktemp "$outdir/co2md.iconv.XXXXXX")" || fail "Unable to create iconv temp file"
  if iconv -f UTF-8 -t UTF-8 "$TMP_OUT" > "$ICONV_TMP" 2>/dev/null; then
    mv "$ICONV_TMP" "$TMP_OUT"
    ICONV_TMP=""
  else
    rm -f "$ICONV_TMP"
    ICONV_TMP=""
  fi
fi

mv "$TMP_OUT" "$OUTPUT_PATH"
TMP_OUT=""
printf 'Wrote %d files to %s\n' "$total" "$OUTPUT_PATH" >&2
```

# co2md.ps1
```powershell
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
```


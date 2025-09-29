#!/usr/bin/env bash
set -euo pipefail

# co2md.sh — dump source tree to Markdown with optional comment stripping and light minify
# macOS-friendly (BSD find/grep/sed). Requires perl.

# Defaults
VERSION="1.2.0"
OUTPUT_PATH="code.md"
ROOT_DIR="."
DRY_RUN=0
REMOVE_COMMENTS=0
REMOVE_DOCSTRINGS=0
MINIFY=0
FORCE_MINIFY=0
OUTPUT_TO_STDOUT=0
REMOVE_PREVIOUS_OUTPUT=0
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
COMPLETION_SHELL=""
ROOT_ABS=""
OUTPUT_ABS=""
ROOT_ENTERED=0
ORIGINAL_PWD="$(pwd)"
COMMAND_NAME="${CO2MD_COMMAND_NAME:-${0##*/}}"

# Comma-separated patterns. Globs for names and substrings for paths.
DEFAULT_EXCLUDE_PATTERNS="attempt_1,node_modules,.idea,fix.sh,com2md.ps1,package-lock.json,code.md,dist,.git,.svn,.DS_Store,vendor,build,coverage,*.min.*,*.map"
EXCLUDE_BASE_PATTERNS="$DEFAULT_EXCLUDE_PATTERNS"
EXCLUDE_EXTRA_PATTERNS=""

INCLUDE_BASE_PATTERNS="" # if empty, include by default extensions below
INCLUDE_EXTRA_PATTERNS=""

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

emit_completion() {
  local shell
  shell="$(lowercase "$1")"
  local cmd="$2"
  [[ -n "$cmd" ]] || cmd="$COMMAND_NAME"
  local func="_${cmd//[^A-Za-z0-9_]/_}_completion"
  local options="--help --version --output --root --dry-run -o --stdout --remove-previous --remove-comments --remove-docstrings --minify --force-minify --add-exclude --set-exclude --add-include --set-include --exclude --include --completion"
  local shells="bash zsh fish"

  case "$shell" in
    bash)
      cat <<EOF
# bash completion for $cmd
$func() {
  local cur prev options_list completion_shells
  COMPREPLY=()
  cur="\${COMP_WORDS[COMP_CWORD]}"
  prev="\${COMP_WORDS[COMP_CWORD-1]}"
  options_list="$options"
  completion_shells="$shells"
  case "\$prev" in
    --output|--root|--exclude|--include|--add-exclude|--add-include|--set-exclude|--set-include)
      COMPREPLY=( \$(compgen -f -- "\$cur") )
      return 0
      ;;
    --completion)
      COMPREPLY=( \$(compgen -W "\$completion_shells" -- "\$cur") )
      return 0
      ;;
  esac
  if [[ "\$cur" == -* ]]; then
    COMPREPLY=( \$(compgen -W "\$options_list" -- "\$cur") )
    return 0
  fi
  COMPREPLY=( \$(compgen -f -- "\$cur") )
  return 0
}
complete -F $func $cmd
EOF
      ;;
    zsh)
      cat <<EOF
#compdef $cmd
local -a _co2md_opts
_co2md_opts=(
  '--help:Show help information'
  '--version:Show version information'
  '--dry-run:List files without writing output'
  '(-o --stdout)-o:Write Markdown output to stdout instead of a file'
  '--stdout:Write Markdown output to stdout instead of a file'
  '--remove-previous:Remove existing output file before writing'
  '--remove-comments:Strip supported comments'
  '--remove-docstrings:Strip docstrings'
  '--minify:Minify whitespace'
  '--force-minify:Force minify even without removal flags'
  '--add-exclude=:Append exclude patterns: '
  '--set-exclude=:Replace default exclude patterns: '
  '--add-include=:Append include patterns: '
  '--set-include=:Replace include patterns: '
  '--output=:Markdown output file:_files'
  '--root=:Root directory to scan:_files -/'
  '--exclude=:Extra exclude patterns: '
  '--include=:Include patterns: '
  '--completion=:Completion shell:(bash zsh fish)'
)
_arguments -s \$_co2md_opts
EOF
      ;;
    fish)
      cat <<EOF
# fish completion for $cmd
complete -c $cmd -l help -d 'Show help information'
complete -c $cmd -l version -d 'Show version information'
complete -c $cmd -l dry-run -d 'List files without writing output'
complete -c $cmd -s o -l stdout -d 'Write Markdown output to stdout instead of a file'
complete -c $cmd -l remove-previous -d 'Remove existing output file before writing'
complete -c $cmd -l remove-comments -d 'Strip supported comments'
complete -c $cmd -l remove-docstrings -d 'Strip docstrings'
complete -c $cmd -l minify -d 'Minify whitespace'
complete -c $cmd -l force-minify -d 'Force minify even without removal flags'
complete -c $cmd -l add-exclude -d 'Append exclude patterns' -r
complete -c $cmd -l set-exclude -d 'Replace exclude patterns' -r
complete -c $cmd -l add-include -d 'Append include patterns' -r
complete -c $cmd -l set-include -d 'Replace include patterns' -r
complete -c $cmd -l output -d 'Markdown output file' -r -F
complete -c $cmd -l root -d 'Root directory to scan' -r -F
complete -c $cmd -l exclude -d 'Extra exclude patterns' -r
complete -c $cmd -l include -d 'Include patterns' -r
complete -c $cmd -l completion -d 'Completion shell' -r -a 'bash zsh fish'
EOF
      ;;
    *)
      fail "Unsupported completion shell '$shell'"
      ;;
  esac
}

absolute_path() {
  local target="$1"
  if [[ "$target" == /* ]]; then
    printf '%s\n' "$target"
    return
  fi

  local resolved=""
  if command -v realpath >/dev/null 2>&1; then
    resolved="$(realpath -m "$target" 2>/dev/null)"
  fi

  if [[ -z "$resolved" ]] && command -v readlink >/dev/null 2>&1; then
    resolved="$(readlink -f "$target" 2>/dev/null || true)"
  fi

  if [[ -z "$resolved" ]] && command -v python3 >/dev/null 2>&1; then
    resolved="$(python3 -c 'import os, sys; print(os.path.abspath(sys.argv[1]))' "$target" 2>/dev/null)"
  fi

  if [[ -z "$resolved" ]] && command -v perl >/dev/null 2>&1; then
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
  require_command mktemp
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
  if (( ROOT_ENTERED )) && [[ -n "$ORIGINAL_PWD" ]]; then
    builtin cd "$ORIGINAL_PWD" >/dev/null 2>&1 || :
  fi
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
  --root <path>                  Root directory to scan (default: current working directory)
  --dry-run                      List files only
  -o, --stdout                   Write Markdown output to stdout instead of a file
  --remove-previous              Remove existing output file before writing
  --remove-comments              Strip single-line and block comments when supported
  --remove-docstrings            Strip PHPDoc and Python triple-quote docstrings
  --minify                       Light minify: collapse spaces and blank lines
  --force-minify                 Apply minify even if no remove flags set
  --add-exclude <csv>            Append exclude patterns (comma-separated)
  --set-exclude <csv>            Replace default exclude patterns (comma-separated)
  --add-include <csv>            Append include patterns (comma-separated)
  --set-include <csv>            Replace include patterns (comma-separated path substrings or globs)
  --exclude <csv>                (alias) Append exclude patterns
  --include <csv>                (alias) Append include patterns
  --completion <shell>           Emit shell completion script for bash|zsh|fish
  --version                      Print version information and exit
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
    --root)
      require_value "$1" "${2-}"
      ROOT_DIR="$2"
      shift 2
      ;;
    --dry-run) DRY_RUN=1; shift;;
    -o|--stdout) OUTPUT_TO_STDOUT=1; shift;;
    --remove-previous) REMOVE_PREVIOUS_OUTPUT=1; shift;;
    --remove-comments) REMOVE_COMMENTS=1; shift;;
    --remove-docstrings) REMOVE_DOCSTRINGS=1; shift;;
    --minify) MINIFY=1; shift;;
    --force-minify) FORCE_MINIFY=1; shift;;
    --set-exclude)
      require_value "$1" "${2-}"
      EXCLUDE_BASE_PATTERNS="${2:-}"
      shift 2
      ;;
    --add-exclude|--extra-exclude)
      require_value "$1" "${2-}"
      EXCLUDE_EXTRA_PATTERNS="${EXCLUDE_EXTRA_PATTERNS},${2:-}"
      shift 2
      ;;
    --set-include)
      require_value "$1" "${2-}"
      INCLUDE_BASE_PATTERNS="${2:-}"
      shift 2
      ;;
    --add-include|--extra-include)
      require_value "$1" "${2-}"
      INCLUDE_EXTRA_PATTERNS="${INCLUDE_EXTRA_PATTERNS},${2:-}"
      shift 2
      ;;
    --exclude)
      warn "--exclude is deprecated; use --add-exclude or --set-exclude"
      require_value "$1" "${2-}"
      EXCLUDE_EXTRA_PATTERNS="${EXCLUDE_EXTRA_PATTERNS},${2:-}"
      shift 2
      ;;
    --include)
      warn "--include is deprecated; use --add-include or --set-include"
      require_value "$1" "${2-}"
      INCLUDE_EXTRA_PATTERNS="${INCLUDE_EXTRA_PATTERNS},${2:-}"
      shift 2
      ;;
    --completion)
      require_value "$1" "${2-}"
      COMPLETION_SHELL="$2"
      shift 2
      ;;
    --version)
      printf '%s %s\n' "$COMMAND_NAME" "$VERSION"
      exit 0
      ;;
    --help|-h) usage; exit 0;;
    *) echo "Unknown arg: $1"; usage; exit 2;;
  esac
done

if [[ -n "$COMPLETION_SHELL" ]]; then
  emit_completion "$COMPLETION_SHELL" "$COMMAND_NAME"
  exit 0
fi

# Normalize CSVs into arrays
IFS=',' read -r -a EXCLUDES <<< "${EXCLUDE_BASE_PATTERNS#,}"
IFS=',' read -r -a EXCLUDE_EXTRA <<< "${EXCLUDE_EXTRA_PATTERNS#,}"
IFS=',' read -r -a INCLUDE_BASE <<< "${INCLUDE_BASE_PATTERNS#,}"
IFS=',' read -r -a INCLUDE_EXTRA <<< "${INCLUDE_EXTRA_PATTERNS#,}"
IFS=',' read -r -a DEFAULTS <<< "${DEFAULT_EXTS}"

clean_array EXCLUDES
clean_array EXCLUDE_EXTRA
clean_array INCLUDE_BASE
clean_array INCLUDE_EXTRA

if ((${#EXCLUDE_EXTRA[@]})); then
  EXCLUDES+=("${EXCLUDE_EXTRA[@]}")
fi

INCLUDES=()
if ((${#INCLUDE_BASE[@]})); then
  INCLUDES+=("${INCLUDE_BASE[@]}")
fi
if ((${#INCLUDE_EXTRA[@]})); then
  INCLUDES+=("${INCLUDE_EXTRA[@]}")
fi

clean_array EXCLUDES
clean_array INCLUDES

if ((${#INCLUDES[@]})); then
  INCLUDE_PATTERNS="$(IFS=','; printf '%s' "${INCLUDES[*]}")"
else
  INCLUDE_PATTERNS=""
fi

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

ROOT_ABS="$(absolute_path "$ROOT_DIR")"
[[ -d "$ROOT_ABS" ]] || fail "Root directory '$ROOT_DIR' not found"
if ! builtin cd "$ROOT_ABS" >/dev/null 2>&1; then
  fail "Unable to enter root directory '$ROOT_ABS'"
fi
ROOT_ENTERED=1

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
  if (( REMOVE_PREVIOUS_OUTPUT )); then
    if [[ -e "$OUTPUT_PATH" ]]; then
      if [[ -d "$OUTPUT_PATH" ]]; then
        fail "Output path '$OUTPUT_PATH' is a directory, cannot remove"
      fi
      rm -f "$OUTPUT_PATH" || fail "Unable to remove existing output file '$OUTPUT_PATH'"
    fi
  fi

  if (( ! OUTPUT_TO_STDOUT )); then
    ensure_output_path "$OUTPUT_PATH"
    outdir="$(dirname "$OUTPUT_PATH")"
    if [[ "$outdir" == "." ]]; then
      outdir="$PWD"
    elif [[ "$outdir" != /* ]]; then
      outdir="$PWD/$outdir"
    fi
    TMP_OUT="$(mktemp "$outdir/co2md.out.XXXXXX")" || fail "Unable to create temporary output file"
  fi
fi

for rel in "${SELECTED[@]}"; do
  idx=$((idx + 1))
  printf '[%d/%d] %s\n' "$idx" "$total" "$rel" >&2
  if (( DRY_RUN )); then
    continue
  fi
  lang="$(lang_tag "$rel")"
  if (( OUTPUT_TO_STDOUT )); then
    printf '# %s\n' "$rel"
    if [[ -n "$lang" ]]; then
      printf '```%s\n' "$lang"
    else
      printf '```\n'
    fi
    process_content "$rel" < "$rel"
    printf '\n```\n\n'
  else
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
  fi
done

if (( DRY_RUN )); then
  printf 'Would write %d files to %s\n' "$total" "$OUTPUT_PATH" >&2
  exit 0
fi

if (( OUTPUT_TO_STDOUT )); then
  printf 'Emitted %d files to stdout\n' "$total" >&2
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

# co2md

Generate a Markdown snapshot of your source tree — comments and docstrings optional.

The project ships with:

- `co2md.sh`: a portable Bash script tested on macOS and Linux
- `co2md.ps1`: a PowerShell implementation for Windows and cross-platform PowerShell Core

Both scripts share the same behaviour: they scan a project directory, honour include/exclude
patterns, optionally strip comments, and emit each file in a fenced Markdown block.

## Features

- Default exclude list for heavy folders (`node_modules`, build artefacts, VCS metadata, etc.)
- Include filtering by extension or explicit pattern overrides
- Optional comment/docstring stripping and light whitespace minification
- Dry-run mode for quick previews
- Safe output handling via temporary files to avoid partial writes
- Shell completion generation for Bash, Zsh, and Fish (`co2md.sh`)

## Requirements

| Platform | Requirements |
| -------- | ------------ |
| macOS    | Bash 4+, `perl`, `find`, `mktemp`, optional `iconv` (all present by default) |
| Linux    | Bash 4+, GNU `find`, `perl`, `mktemp`, optional `iconv` |
| Windows  | PowerShell 5.1+ or PowerShell 7+, .NET regular expressions |

## Installation

### macOS / Linux

1. Copy the Bash script into your PATH (use `install` to set permissions):
   ```bash
   sudo install -m 755 ./co2md.sh /usr/local/bin/co2md
   ```
2. (Optional) Generate shell completion:
   ```bash
   # Bash
   co2md --completion bash | sudo tee /usr/local/etc/bash_completion.d/co2md >/dev/null

   # Zsh
   sudo mkdir -p /usr/local/share/zsh/site-functions
   co2md --completion zsh | sudo tee /usr/local/share/zsh/site-functions/_co2md >/dev/null

   # Fish
   mkdir -p ~/.config/fish/completions
   co2md --completion fish > ~/.config/fish/completions/co2md.fish
   ```
   Reload your shell or run `compinit`/`source ~/.config/fish/completions/co2md.fish` to activate.
3. Verify:
   ```bash
   co2md --dry-run
   co2md --help
   ```

If you prefer Homebrew-style shims, you can symlink the script into `/usr/local/bin` instead.

### Windows (PowerShell)

1. Copy `co2md.ps1` to a folder listed in `$env:PATH` or to your PowerShell user scripts folder:
   ```powershell
   $destination = "$env:USERPROFILE\Documents\PowerShell\Scripts"
   New-Item -ItemType Directory -Path $destination -Force | Out-Null
   Copy-Item -Path .\co2md.ps1 -Destination (Join-Path $destination 'co2md.ps1')
   ```
2. Optionally create a simple wrapper function or alias in your profile (`$PROFILE`):
   ```powershell
   function co2md { pwsh -File "$destination\co2md.ps1" @args }
   ```
3. Restart PowerShell and confirm:
   ```powershell
   co2md -DryRun
   co2md -Help
   ```

PowerShell Core (7+) users on macOS/Linux can also use `co2md.ps1`; the script resolves paths
cross-platform.

## Usage

### Bash (`co2md`)

```
co2md [options]

Options:
  --output <path>                Markdown output file (default: code.md)
  --root <path>                  Root directory to scan (default: current working directory)
  --dry-run                      List files only
  --remove-comments              Strip single-line and block comments when supported
  --remove-docstrings            Strip PHPDoc and Python triple-quote docstrings
  --minify                       Light minify: collapse spaces and blank lines
  --force-minify                 Apply minify even if no remove flags set
  --add-exclude <csv>            Append exclude patterns (comma-separated)
  --set-exclude <csv>            Replace default exclude patterns (comma-separated)
  --add-include <csv>            Append include patterns (comma-separated)
  --set-include <csv>            Replace include patterns (comma-separated path substrings or globs)
  --completion <shell>           Emit shell completion script for bash|zsh|fish
  --version                      Print version information and exit
  --help                         Show usage
```

### PowerShell (`co2md.ps1` / `co2md`)

```
pwsh -File co2md.ps1 [parameters]

Parameters mirror the Bash flags, replacing `--` with `-` (e.g. `-DryRun`, `-AddExclude`, `-SetInclude`).
```

### Examples

- Preview what will be exported:
  ```bash
  co2md --dry-run
  ```
- Export only PowerShell & shell scripts from a specific root:
  ```bash
  co2md --root ../proj --set-include sh,ps1 --output scripts.md
  ```
- Strip comments/docstrings and force whitespace minification:
  ```bash
  co2md --remove-comments --remove-docstrings --force-minify
  ```

## Contributing

Issues and pull requests are welcome. Before submitting changes, run:

```bash
bash -n co2md.sh
co2md --dry-run
```

If you have PowerShell available:

```powershell
pwsh -NoLogo -Command "& ./co2md.ps1 -DryRun"
```

## License

MIT

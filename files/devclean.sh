# devclean: free disk space by removing caches and build output that tools
# regenerate on their own. Packaged by modules/darwin/devclean.nix.

usage() {
  cat <<EOF
Usage: devclean [-n] [-y] [--system] [DIR...]

Removes:
  - the uv cache
  - tool caches: Gradle (~/.gradle/caches, wrapper/dists), ~/.cache/nix,
    ~/.cache/codex-runtimes, ~/.pub-cache (also drops 'dart pub global'
    packages)
  - iOS simulator devices whose runtime is gone
  - Flutter versions installed by mise that no config asks for
  - project build output under DIR (default: \$HOME; always skipping ~/Library and
    ~/.* folders): node_modules, .next, .turbo, .parcel-cache,
    .svelte-kit, .astro, .dart_tool, .venv, Python tool caches, Rust target/,
    Flutter build/ and Gradle project .gradle/
  - project Nix GC roots (.cache/gcroots, .devenv/gc), so the Nix step can
    free the dev shells they pin; they come back on the next 'nix develop'
    or 'devenv shell'
  - last, unused Nix store paths and old generations (nix-collect-garbage -d)

Options:
  -n, --dry-run   show what would go and how big it is; delete nothing
  -y, --yes       delete project folders without asking
      --system    also collect system Nix generations (asks for sudo)
  -h, --help      show this help

Projects need reinstalling afterwards (npm install, cargo build,
flutter pub get, ...).
EOF
}

dry_run=0
assume_yes=0
system=0
roots=()

while (($#)); do
  case "$1" in
    -n | --dry-run) dry_run=1 ;;
    -y | --yes) assume_yes=1 ;;
    --system) system=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      echo "devclean: unknown option $1" >&2
      usage >&2
      exit 2
      ;;
    *) roots+=("$1") ;;
  esac
  shift
done
((${#roots[@]})) || roots=("$HOME")

step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
warn() { printf 'devclean: %s\n' "$*" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

free_space() { df -h "$HOME" | awk 'NR==2 {print $4}'; }
before=$(free_space)

step "uv cache"
if have uv; then
  du -sh "$(uv cache dir)" 2>/dev/null || true
  if ((!dry_run)); then
    # Running uvx processes (MCP servers, for example) hold the cache lock.
    UV_LOCK_TIMEOUT=10 uv cache clean ||
      warn "uv cache is in use; skipped. Quit what's using uv and run 'uv cache clean'."
  fi
else
  echo "uv not found; skipped"
fi

step "Tool caches"
caches=(
  "$HOME/.gradle/caches"
  "$HOME/.gradle/wrapper/dists"
  "$HOME/.cache/nix"
  "$HOME/.pub-cache"
)
# Codex downloads its runtimes again on start, but not while one is running.
if pgrep -xq codex; then
  echo "codex is running; skipping ~/.cache/codex-runtimes"
else
  caches+=("$HOME/.cache/codex-runtimes")
fi
found=()
for dir in "${caches[@]}"; do
  [[ -d "$dir" ]] && found+=("$dir")
done
if ((${#found[@]})); then
  du -sh "${found[@]}" 2>/dev/null || true
  if ((!dry_run)); then
    if have gradle; then gradle --stop >/dev/null 2>&1 || true; fi
    pkill -f GradleDaemon 2>/dev/null || true
    rm -rf "${found[@]}"
  fi
else
  echo "nothing to clean"
fi

step "Unavailable iOS simulators"
if have xcrun && xcrun simctl help >/dev/null 2>&1; then
  # Devices whose runtime is no longer installed.
  unavailable=$(xcrun simctl list devices unavailable | grep -c '(unavailable' || true)
  echo "$unavailable unavailable device(s)"
  if ((!dry_run && unavailable > 0)); then
    xcrun simctl delete unavailable
  fi
else
  echo "Xcode simulators not installed; skipped"
fi

step "mise Flutter versions"
if have mise; then
  if ((dry_run)); then
    mise prune --dry-run flutter 2>&1 | grep -i 'prunable' || echo "nothing to prune"
  else
    mise prune -y flutter 2>&1 | tail -n 1
  fi
else
  echo "mise not found; skipped"
fi

step "Project build output under ${roots[*]}"
list=$(mktemp)
trap 'rm -f "$list"' EXIT
for root in "${roots[@]}"; do
  root=${root%/}
  find "$root" -xdev \
    \( -path "$HOME/Library" -o -path "$HOME/.*" \) -prune -o \
    -type d \( \
    -name node_modules -o -name .next -o -name .turbo -o -name .parcel-cache \
    -o -name .svelte-kit -o -name .astro -o -name .dart_tool -o -name .venv \
    -o -name .pytest_cache -o -name .mypy_cache -o -name .ruff_cache \
    -o -name __pycache__ \
    -o -path '*/.cache/gcroots' -o -path '*/.devenv/gc' \
    -o \( -name target -execdir test -f Cargo.toml \; \) \
    -o \( -name build -execdir test -f pubspec.yaml \; \) \
    -o \( -name .gradle -execdir test -f settings.gradle -o -f settings.gradle.kts \; \) \
    \) -prune -print0 2>/dev/null || true # unreadable folders make find exit 1
done >"$list"

if [[ ! -s "$list" ]]; then
  echo "nothing to clean"
else
  count=$(tr -cd '\0' <"$list" | wc -c | tr -d ' ')
  xargs -0 du -sk <"$list" 2>/dev/null | sort -nr |
    awk -v n="$count" '
      { total += $1 }
      NR <= 15 { printf "%7.1fG  %s\n", $1 / 1048576, $2 }
      END { printf "%d folders, %.1fG in total\n", n, total / 1048576 }'

  if ((!dry_run)); then
    answer=y
    if ((!assume_yes)); then
      read -r -p "Delete these folders? [y/N] " answer
    fi
    if [[ "$answer" == [yY]* ]]; then
      xargs -0 rm -rf <"$list"
      echo "deleted"
    else
      echo "kept"
    fi
  fi
fi

# Last, so it also frees the dev shells whose project GC roots went above.
step "Nix store"
if have nix-collect-garbage; then
  if ((dry_run)); then
    nix-collect-garbage -d --dry-run 2>&1 | tail -n 3
  else
    nix-collect-garbage -d 2>&1 | tail -n 1
    if ((system)); then
      # sudo's own PATH doesn't include the Nix profile, so pass the full path.
      sudo "$(command -v nix-collect-garbage)" -d 2>&1 | tail -n 1
    fi
  fi
else
  echo "nix-collect-garbage not found; skipped"
fi

step "Free space"
if ((dry_run)); then
  echo "$before (dry run: nothing deleted)"
else
  echo "$before before, $(free_space) now"
fi

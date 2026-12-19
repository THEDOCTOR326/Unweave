#!/bin/zsh
# Before anything goes to GitHub: checks every file `git add -A` would upload (what is staged now plus
# everything not ignored) and fails if one sits in a private folder or carries personal details.
# The words to look for are read at run time, so this script itself names nothing private:
#   - titles of the songs in this Mac's Unweave library;
#   - one word or phrase per line from replica/private-words.txt (git-ignored), if it exists;
#   - home-folder paths and Gmail addresses.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT

# A copy of the index, so the real one (what is staged now) is left exactly as it is.
cp .git/index "$TMP/index"
GIT_INDEX_FILE="$TMP/index" git add -A
files=("${(@f)$(GIT_INDEX_FILE="$TMP/index" git ls-files --cached)}")

bad=0
for f in "${files[@]}"; do
  case "$f" in
    engine/.venv/*|build/*|replica/*|docs/superpowers/*|.superpowers/*|*__pycache__*|*.pyc|*.DS_Store)
      echo "✗ private or generated file: $f"; bad=1 ;;
  esac
done

print -r -- "/Users/" > "$TMP/words"
print -r -- "@gmail.com" >> "$TMP/words"
[[ -f replica/private-words.txt ]] && grep -v '^[[:space:]]*$' replica/private-words.txt >> "$TMP/words"
for song in "$HOME/Library/Application Support/Unweave/Library"/*/song.json(N); do
  /usr/bin/plutil -extract title raw -o - "$song" >> "$TMP/words" 2>/dev/null && echo >> "$TMP/words"
done
grep -v '^[[:space:]]*$' "$TMP/words" > "$TMP/words.clean"

if GIT_INDEX_FILE="$TMP/index" git grep --cached -I -n -i -F -f "$TMP/words.clean" -- . ':!scripts/check_shareable.sh' > "$TMP/hits"; then
  echo "✗ personal or private text in files to be uploaded:"; cut -c1-160 "$TMP/hits"; bad=1
fi

# Commit authors are public too: only GitHub's private noreply addresses may appear in the history.
if git rev-parse -q --verify HEAD >/dev/null; then
  emails="$(git log --branches --tags --format='%ae%n%ce' | sort -u | grep -vE '@users\.noreply\.github\.com$|^noreply@github\.com$' || true)"
  if [[ -n "$emails" ]]; then
    echo "✗ $(echo "$emails" | wc -l | tr -d ' ') commit address(es) in the history aren't GitHub noreply ones (a personal email would go public)"
    bad=1
  fi
fi

(( bad == 0 )) && echo "✓ ${#files[@]} files to upload, nothing private in them"
exit $bad

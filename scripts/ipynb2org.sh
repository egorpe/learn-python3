#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
force=false
case "${1:-}" in
    --force) force=true; shift ;;
    -h|--help) printf 'Usage: %s [--force] [directory]\n' "$0"; exit 0 ;;
esac
if (( $# > 1 )); then
    printf 'Usage: %s [--force] [directory]\n' "$0" >&2
    exit 2
fi

# By default, locate notebooks relative to scripts/, not the caller's cwd.
cd -- "${1:-$script_dir/../notebooks}"

if ! command -v pandoc >/dev/null 2>&1; then
    printf 'Error: pandoc is not installed or not on PATH.\n' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/notebook.lua" <<'LUA'
function Pandoc(doc)
    local path = PANDOC_STATE.input_files[1]
    local stem = path:match('[^/]+$'):gsub('%.ipynb$', '')
    local name = stem:gsub('^%d+_', '')
    local words = name:gsub('[_%-]+', ' '):gsub('%s+', ' ')
    words = words:gsub('^%s+', ''):gsub('%s+$', '')
    if words == '' then words = stem end

    -- Capitalise each word, retaining digits (e.g. testing2 -> Testing2).
    local title = words:lower():gsub('%S+', function(word)
        return word:sub(1, 1):upper() .. word:sub(2)
    end)
    local label = words:lower():gsub('[^a-z0-9]+', '-')
    label = label:gsub('^-', ''):gsub('-$', '')
    if label == '' then label = 'notebook' end
    local session = '*python-' .. label .. '*'

    -- Flatten notebook cell wrappers to retain native Python Babel blocks.
    doc = doc:walk {
        Div = function(d)
            if d.classes:includes('cell') then
                return d.content
            end
        end
    }

    table.insert(doc.blocks, 1, pandoc.RawBlock('org',
        '#+TITLE: ' .. title .. '\n' ..
        '#+PROPERTY: header-args:python :session ' .. session .. '\n' ..
        '#+STARTUP: overview' .. '\n' ..
        '#+OPTIONS: toc:2 num:nil' .. '\n' ..
        '#+TODO: TODO(t) DOING(i) | DONE(d) SKIPPED(s)' .. '\n\n'))
    return doc
end
LUA

# Preserve the original notebooks and skip existing Org files by default.
while IFS= read -r -d '' input; do
    output="${input%.ipynb}.org"
    if [[ -e "$output" && "$force" == false ]]; then
        printf 'SKIP %s (already exists)\n' "$output"
        continue
    fi

    pandoc -f ipynb -t org \
        --ipynb-output=none \
        --lua-filter="$work/notebook.lua" \
        "$input" -o "$work/result.org"
    mv -f "$work/result.org" "$output"
    printf 'OK   %s\n' "$output"
done < <(find . -type f -name '*.ipynb' -print0)

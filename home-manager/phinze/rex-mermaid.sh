# Draw a Mermaid diagram to a PNG and print its path, for rex-pages.lua.
# usage: rex-mermaid SOURCE wide|narrow. PELE is recto's vendored renderer.
src=$1 shape=${2:-wide} width=1000
if [ "$shape" = narrow ]; then
  width=480
  src=$(printf '%s' "$src" | sed -E '1s/^([[:space:]]*(flowchart|graph))[[:space:]]+LR/\1 TD/')
fi
dir=${XDG_CACHE_HOME:-$HOME/.cache}/rex-pages
mkdir -p "$dir"
name=$(printf '%s\n%s\n%s' "$PELE" "$shape" "$src" | sha256sum | cut -c1-32)
out=$dir/$name.png
[ -s "$out" ] && { echo "$out"; exit; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
json=$(jq -Rs 'gsub("<"; "\\u003c")' <<<"$src" | sed 's/\\\\u003c/\\u003c/g')
cat >"$work/d.html" <<HTML
<!doctype html><meta charset=utf8>
<style>body{margin:0;background:#292c3c}#o{padding:16px;filter:invert(.92) hue-rotate(180deg);font:16px sans-serif}</style>
<div id=o></div><script src="file://$PELE"></script><script>
let bad='';pele.mount(document.getElementById('o'),$json,{links:false,images:false,onError:e=>bad=String(e&&e.message||e)});
document.body.dataset.h=bad?'error '+bad:Math.ceil(document.getElementById('o').getBoundingClientRect().height)</script>
HTML
shoot() { chromium --headless --disable-gpu --hide-scrollbars --user-data-dir="$work/p" --allow-file-access-from-files "$@" "file://$work/d.html" 2>"$work/err"; }
h=$(shoot --window-size="$width,800" --dump-dom | grep -o 'data-h="[^"]*"' | cut -d'"' -f2)
case $h in '' | *[!0-9]*) echo "${h:-chromium drew nothing}" >&2; exit 1 ;; esac
shoot --window-size="$width,$h" --force-device-scale-factor=3 --screenshot="$work/o.png" >/dev/null
mv "$work/o.png" "$out"
echo "$out"

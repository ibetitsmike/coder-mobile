# Only reads.

# One letter for each name on the input: d folder, f file, o other. In capitals for a link, by its target.
kinds() {
  xargs -0 sh -c 'for f; do
    k=o
    if [ -d "$f" ]; then k=d; elif [ -f "$f" ]; then k=f; fi
    if [ -L "$f" ]; then case $k in d) k=D ;; f) k=F ;; *) k=O ;; esac; fi
    printf %s $k
  done' sh
}

# Answers with the names on the input, each one ended by a zero byte.
list() {
  names=$(encode)
  say names "$names"
  say kinds "$(printf %s "$names" | base64 -d | kinds)"
  say stats "$(printf %s "$names" | base64 -d | stats 2>/dev/null | encode)"
}

op_ls() {
  if cd -P "$text" 2>/dev/null && [ -r . ]; then
    say pwd "$(printf %s "$PWD" | encode)"
    limit=$1
    set -- .* *
    n=0
    for f; do
      case $f in . | ..) continue ;; esac
      [ -e "$f" ] || [ -L "$f" ] || continue
      [ $n = "$limit" ] && break
      n=$((n + 1))
      printf './%s\0' "$f"
    done | list
  else reason; fi
}

op_find() {
  if cd -P "$text" 2>/dev/null && [ -r . ]; then
    decode "$2" || return
    find . -xdev ! -name . -iname "$text" -print0 2>/dev/null |
      tr '\n\0' '\0\n' | head -n "$1" | tr '\n\0' '\0\n' | list
  else reason; fi
}

op_at() {
  if [ ! -e "$text" ] && [ ! -L "$text" ]; then r=gone; return; fi
  printf '%s\0' "$text" | list
  [ -L "$text" ] && [ -e "$text" ] && say target "$(printf '%s\0' "$text" | stats -L | encode)"
}

op_read() {
  if [ -f "$text" ] && [ -r "$text" ]; then
    say data "$(dd if="$text" bs="$1" skip="$2" count=1 2>/dev/null | encode)"
  else reason; fi
}

serve 'ls find at read sum'

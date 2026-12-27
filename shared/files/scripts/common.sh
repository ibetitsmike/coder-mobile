# Sent to a shell in the workspace, followed by browse.sh or change.sh.
# See README.md for the requests and the answers.
export LC_ALL=C
PATH=$PATH:/usr/bin:/bin
nonce=$1
first=$PWD
# The x keeps a newline at the end of the path.
start=$(cd -P . && printf %sx "$PWD")
start=${start%x}

encode() { base64 | tr -d '\n'; }
say() { printf '%s %s\n' "$id" "$*"; }

# Sets text. BusyBox decodes damaged Base64 to a shorter text without an error, so only one that
# gives the same Base64 again counts.
decode() {
  text=$(printf %s "$1" | base64 -d 2>/dev/null; echo x)
  text=${text%x}
  [ "$(printf %s "$text" | encode)" = "$1" ] || { r=failed; return 1; }
}

if [ "$(stat -c %s / 2>/dev/null)" ]; then
  stats() { xargs -0 stat "$@" -c '%f %s %Y' --; }
else
  stats() { xargs -0 stat "$@" -f '%Xp %z %m' --; }
fi

# Why the path in text cannot be used.
reason() {
  if [ ! -e "$text" ]; then r=gone
  elif [ ! -r "$text" ] || { [ -d "$text" ] && [ ! -x "$text" ]; }; then r=denied
  else r=failed; fi
}

op_sum() {
  if [ -f "$text" ] && [ -r "$text" ]; then say sum "$(cksum < "$text")"; else reason; fi
}

serve() {
  for tool in base64 cksum cut dd find head mktemp sed stat tr wc xargs; do
    command -v $tool > /dev/null || { printf '%s missing %s\n' "$nonce" $tool; exit 1; }
  done
  [ "$(echo eA== | base64 -d 2>/dev/null)" = x ] || { printf '%s missing base64\n' "$nonce"; exit 1; }
  printf '%s ready %s %s %s\n' "$nonce" "$(printf %s "${HOME:-/}" | encode)" "$(printf %s "$start" | encode)" \
    "$(printf %s "${CODER_AGENT_BLOCK_FILE_TRANSFER:-false}" | encode)"
  while IFS=' ' read -r id op path a b; do
    [ "$op" = quit ] && exit 0
    r=ok detail=
    if decode "$path"; then
      case " $1 " in *" $op "*) ;; *) text= ;; esac
      # bash keeps // at the start of a path, which the checks on paths would not recognize.
      case $text in //*) r=failed ;; /*) "op_$op" "$a" "$b" ;; *) r=failed ;; esac
    fi
    say end $r "$(printf %s "$detail" | encode)"
  done
}

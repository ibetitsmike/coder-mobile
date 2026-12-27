# Changes files. A session does one upload at a time.
temp=
trap '[ -z "$temp" ] || rm -f -- "$temp"' EXIT

try() { detail=$("$@" 2>&1 > /dev/null) || r=failed; }
exists() { [ -e "./$name" ] || [ -L "./$name" ]; }

# Sets name, which must be the name of an entry and not a path.
entry() {
  decode "$1" || return 1
  name=$text
  case $name in '' | . | .. | */*) r=name; return 1 ;; esac
}

# Goes to the folder in text, which must be the one the app showed, without links on the way.
# From here on the entry is ./$name, so a path that changes meanwhile leads nowhere else.
enter() {
  folder=$text
  [ -z "$temp" ] || { r=failed; return 1; }
  cd -P "$folder" 2>/dev/null || { reason; return 1; }
  [ "$PWD" = "$folder" ] || { r=moved; return 1; }
  entry "$1" || return 1
  target=${folder%/}/$name
}

# Succeeds when one of the paths on the input is the target or in it.
holds() {
  while IFS= read -r line; do
    case $line/ in "$1"/*) return 0 ;; esac
  done
  return 1
}

# Succeeds when the entry is the given path or a folder above it, however that is spelled.
above() {
  path=$1
  while :; do
    case $path in /?*) ;; *) return 1 ;; esac
    [ "./$name" -ef "$path" ] && return 0
    path=${path%/*}
  done
}

# Refuses what holds the home folder, the agent's folder or a mounted file system.
removable() {
  exists || { r=gone; return 1; }
  home=$(cd -P "$HOME" 2>/dev/null && printf %sx "$PWD")
  for path in "$HOME" "${home%x}" "$first" "$start"; do
    case $path/ in "$target"/*) r=home; return 1 ;; esac
  done
  # Only the link goes, so nothing in its target matters.
  [ -L "./$name" ] && return 0
  if above "$HOME" || above "$start"; then r=home; return 1; fi
  if [ -r /proc/self/mountinfo ]; then
    # The kernel writes these characters as octal numbers.
    # The slash keeps a trailing newline out of the command substitution.
    escaped=$(printf %s/ "$target" | sed -e ':a' -e '$!{N;ba' -e '}' -e 's/\\/\\134/g;s/ /\\040/g;s/	/\\011/g;s/\n/\\012/g')
    cut -d' ' -f5 /proc/self/mountinfo | holds "${escaped%/}" && r=mount
  else
    mount | sed 's/^.* on \(.*\) (.*$/\1/' | holds "$target" && r=mount
  fi
  [ $r = ok ]
}

op_count() {
  enter "$1" && removable || return
  say count $(($(find "./$name" -xdev -print0 2>/dev/null | tr '\n\0' '\0\n' | head -n "$2" | wc -l) - 1))
}

op_rm() {
  enter "$1" && removable || return
  # The entry can have become a folder since the app listed it. Without -r that one stays.
  if [ "$2" = folder ]; then try rm -rf -- "./$name"; else try rm -f -- "./$name"; fi
}

op_mkdir() {
  enter "$1" || return
  if exists; then r=exists; else try mkdir -- "./$name"; fi
}

# Removes the upload's file once this shell is gone. The trap is not enough: when the
# connection stays away, the agent closes the terminal and kills the shell at once.
watch() {
  (
    trap '' HUP
    while kill -0 $$; do sleep 2; done
    rm -f -- "$temp"
  ) < /dev/null > /dev/null 2>&1 3>&- &
}

# Starts an upload into a hidden file. mktemp makes a new one that nobody else can read.
op_new() {
  enter "$1" || return
  if detail=$(mktemp ./.coder-upload-XXXXXXXXXX 2>&1); then
    temp=$detail detail=
    watch
    exec 3>> "$temp"
  elif [ -w . ]; then r=failed
  else r=denied; fi
}

op_part() {
  [ "$temp" ] || { r=failed; return; }
  # Data sent before this can be lost, because some shells read ahead when they read a line.
  say go
  detail=$({ head -c "$1" | base64 -d >&3; } 2>&1) && return
  # The rest of the part would be read as requests.
  say end failed "$(printf %s "$detail" | encode)"
  exit 1
}

op_check() { if [ "$temp" ]; then say sum "$(cksum < "$temp")"; else r=failed; fi; }

# Gives the upload its name: new for a free one, replace for that of a file.
op_save() {
  [ "$temp" ] || { r=failed; return; }
  entry "$1" || return
  exec 3>&-
  if [ "$2" = replace ]; then
    if [ -L "./$name" ]; then r='link'
    elif [ ! -f "./$name" ]; then exists && r=exists || r=gone
    elif [ ! -w "./$name" ]; then r=denied
    else
      set -- $(printf '%s\0' "./$name" | stats)
      try chmod "$(printf %o $((0x$1 & 0777)))" "$temp"
      [ $r = ok ] && try mv -f -- "$temp" "./$name"
    fi
  elif exists; then r=exists
  else
    try chmod "$(printf %o $((0666 & ~0$(umask))))" "$temp"
    # Unlike mv, ln never replaces a file that appeared meanwhile.
    [ $r = ok ] && try ln -- "$temp" "./$name"
    [ $r = ok ] && rm -f -- "$temp"
  fi
  [ $r = ok ] && temp=
}

serve 'count rm mkdir new part check save sum'

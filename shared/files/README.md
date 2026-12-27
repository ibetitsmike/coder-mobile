# Files in a workspace

The apps list, read and change a workspace's files with these scripts, over the
same route as their terminal. `DECISIONS.md` P83 says why and what the apps
show. `shared/fixtures/contracts/workspace-files.json` has captured requests and
answers for the tests of both apps.

- `scripts/common.sh`: the loop that answers requests.
- `scripts/browse.sh`: only reads. The app sends `common.sh` and `browse.sh`.
- `scripts/change.sh`: deletes, makes folders and uploads. The app sends
  `common.sh` and `change.sh`, in a session of its own.
- `test_scripts.py`: runs the scripts on this computer and in containers.

## Starting a session

Open `GET /api/v2/workspaceagents/{id}/pty` with `backend_type=buffered`, a new
`reconnect` ID, a size, and this `command`, which is the same for every script:

```
exec /bin/sh -c 'stty raw -echo && printf "%s load\n" "$1" && eval "$(head -c "$2")"' coder-mobile-files NONCE LENGTH
```

NONCE is 16 random hexadecimal digits, new for every session. LENGTH is the
script's size in bytes. Any login shell can parse this line, among them fish,
tcsh and nushell. The script itself is not part of the command, because the
agent reads the message that starts a terminal with one `Read`, so a long
command can arrive in part.

1. Wait for `NONCE load`, then send the script.
2. Wait for `NONCE ready HOME FOLDER BLOCKED`. HOME is the home folder, FOLDER
   the one the session started in, and BLOCKED the value of
   `CODER_AGENT_BLOCK_FILE_TRANSFER` or `false`. All three are in Base64.
   `NONCE missing TOOL` means that the workspace lacks a tool. A session that
   closes before `load` has no shell for this.

The server takes only binary WebSocket messages. Ignore every line that does not
start with what the app waits for: startup files can print, and a line can end
with a carriage return.

Never connect to a session again: the agent would replay old output. After a
lost connection start a new one.

## Requests

One line each: `ID OPERATION PATH A B`. ID is NONCE, a dash and a counter. PATH
is absolute, in Base64, and has one slash in front: `//` is refused. Send the
next request only after the answer's last line, `ID end RESULT DETAIL`. DETAIL is
a tool's error message in Base64 and often empty.

| Operation | A | B | Answer before `end` |
| --- | --- | --- | --- |
| `ls` | limit | | `pwd`: the real path. `names`, `kinds`, `stats` |
| `find` | limit | pattern | `names`, `kinds`, `stats` |
| `at` | | | The same for one path, and `target` for a link |
| `read` | block size | block number | `data`. Less than a block is the end |
| `sum` | | | `sum`: the output of `cksum`, a CRC and the size |
| `count` | name | limit | `count`: the entries in that folder |
| `rm` | name | `folder` or nothing | |
| `mkdir` | name | | |
| `new` | name | | Starts an upload into the folder PATH |
| `part` | length | | `go`, then send LENGTH characters of Base64 |
| `check` | | | `sum` of the upload |
| `save` | name | `new` or `replace` | Gives the upload its name |

- A name is bytes and not always UTF-8. Keep the bytes that came and send those
  back. Text is only for the screen: two files can look the same as text, and a
  name made from text again can be that of the other file.
- `names` is Base64 of the names, each with `./` in front and a zero byte at the
  end. `at` gives the path as it was sent.
- `kinds` has one letter for each name: `d` folder, `f` file, `o` other. A
  capital letter is a link to one, and `O` also a broken link.
- `stats` is Base64 of one line for each name: mode in hexadecimal, size, and
  date in seconds since 1970. A file that goes away meanwhile has no line. When
  the numbers differ, ask again.
- A limit of 5,001 tells whether there are more than 5,000.
- `pattern`, `name` and PATH are in Base64. A pattern is `*text*`, with a
  backslash before each `*`, `?`, `[` and `\` of the text. Only the letters A to
  Z match in both cases.
- For `rm`, `count`, `mkdir` and `new`, PATH is the folder and `name` the entry
  in it. For `part`, `check` and `save`, PATH is `/`.
- `rm` removes a folder only with `folder`. Without it a folder is refused with
  `failed`. A link is removed in both cases, never its target.
- Send nothing after `part` before `go`. Some shells read ahead and lose it.
- `quit` ends the session and has no answer. It also removes an upload without
  a name. To cancel during a part, send the rest of the part first.

RESULT is one of:

- `ok`.
- `gone`: no such file, or a broken link.
- `denied`: no permission.
- `failed`: anything else, also damaged Base64. After a failed `part` the
  session ends.
- `exists`: the name is taken.
- `link`: `replace` does not write through a link.
- `name`: not the name of an entry.
- `moved`: the folder's real path is not PATH.
- `home`: the entry is or holds the home folder or the agent's folder.
- `mount`: the entry is or holds a mounted file system.

## Rules for clients

- After `quit`, wait up to 2 seconds for the server to close the socket (code
  4000), and only then cut it. A client that cuts it at once can lose the
  `quit`, and the script stays until the agent gives up on the session, about
  five minutes later.
- The script cannot stop in the middle of a request. To cancel a listing or a
  search, close the session and start a new one with the next request.
- Connections can go through a workspace proxy. All sessions of a page count
  failed handshakes together, so that after two the next one goes to the
  deployment itself.
- One session answers one request at a time. A download has a session of its
  own.
- Send `folder` with `rm` only when the question said that a folder and what is
  in it goes. A link to a folder counts as a link. The list can be hours old, and
  a file can have become a folder since.
- `failed` for a folder can mean that a part of it is gone already. Say so, and
  list again.
- Compare the size that the phone's file provider gave with what arrived before
  `check`. A stream can end early without an error, and the checksum then fits
  the short file.

## Rules for changes to the scripts

- They run in `dash`, BusyBox, `bash` and the `bash` 3.2 of macOS, as `sh`. Run
  the tests for `rm` with each: `bash` keeps `//` in front of a path and BusyBox
  decodes damaged Base64 without an error. Both have deleted the wrong folder.
- `browse.sh` changes nothing in the workspace.
- A path from the app is only ever a quoted variable, never part of a command.
- An upload stays in a hidden file, `.coder-upload-` and ten random characters,
  that only its owner can read, until `save`. When the session
  ends in any way but a restart of the machine, that file goes away.

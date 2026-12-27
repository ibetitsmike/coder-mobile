import base64
from contextlib import suppress
import json
import os
import pty
import select
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE_PATH = ROOT / "shared/fixtures/contracts/workspace-files.json"
SCRIPTS = ROOT / "shared/files/scripts"
FIXTURE = json.loads(FIXTURE_PATH.read_text())
COMMAND = FIXTURE["command"]
WRITE = "--write" in sys.argv
DOCKERFILE = """FROM alpine:3
RUN apk add --no-cache fish tcsh zsh nushell bash dash mksh && mkdir -p /root/.config/fish /root/.config/nushell && echo 'echo hello from fish; set -x LC_ALL C' > /root/.config/fish/config.fish && echo 'echo hello from tcsh' > /root/.tcshrc && echo 'echo hello from zsh' > /root/.zshenv && echo 'print hello' > /root/.config/nushell/env.nu
"""


def encode(value):
    return base64.b64encode(value.encode() if isinstance(value, str) else value).decode()


def decode(value):
    return base64.b64decode(value)


def require_docker():
    try:
        result = subprocess.run(["docker", "info"], capture_output=True)
    except OSError:
        result = None
    if result is not None and result.returncode == 0:
        return
    if "CI" in os.environ:
        raise AssertionError("docker info is not working")
    raise unittest.SkipTest("docker info is not working")


class Session:
    def __init__(self, argv, script="browse", nonce=None, env=(), folder=None, local=False):
        self.nonce = nonce or secrets.token_hex(8)
        source = (SCRIPTS / "common.sh").read_bytes()
        source += (SCRIPTS / f"{script}.sh").read_bytes()
        command = COMMAND.format(nonce=self.nonce, length=len(source))
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            if local:
                if folder:
                    os.chdir(folder)
                for item in env:
                    key, value = item.split("=", 1)
                    os.environ[key] = value
            os.execvp(argv[0], list(argv) + [command])
        self.buffer, self.counter = b"", 0
        self.load_line = self.until("load").decode()
        self.put(source)
        self.ready_line = self.until("ready").decode()
        self.home, self.start, self.blocked = [decode(item).decode() for item in self.ready_line.encode().split(b" ")[2:5]]

    def until(self, wanted):
        while True:
            line = self.line()
            if line.startswith(f"{self.nonce} missing".encode()):
                raise RuntimeError(line.decode())
            if line.startswith(f"{self.nonce} {wanted}".encode()):
                return line

    def put(self, data):
        while data:
            data = data[os.write(self.fd, data[:4096]):]

    def line(self):
        while b"\n" not in self.buffer:
            ready, _, _ = select.select([self.fd], [], [], 25)
            if not ready:
                raise TimeoutError("timeout " + repr(self.buffer[-300:]))
            chunk = os.read(self.fd, 65536)
            if not chunk:
                raise RuntimeError("closed " + repr(self.buffer[-300:]))
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        return line.strip(b"\r")

    def send(self, operation, path="/", *arguments):
        self.counter += 1
        request_id = f"{self.nonce}-{self.counter}"
        self.put((" ".join([request_id, operation, encode(path), *map(str, arguments)]) + "\n").encode())
        return request_id

    def ask(self, operation, path="/", *arguments, data=None):
        request_id = self.send(operation, path, *arguments)
        answer = {}
        while True:
            line = self.line()
            if not line.startswith(request_id.encode() + b" "):
                continue
            fields = line.split(b" ", 2)[1:]
            key = fields[0].decode()
            value = fields[1] if len(fields) > 1 else b""
            if key == "go" and data is not None:
                self.put(data)
            if key == "end":
                ending = value.split(b" ")
                answer.update(end=ending[0].decode(), why=decode(ending[1]).decode() if len(ending) > 1 else "")
                return answer
            answer[key] = value

    def entries(self, path, limit=5001):
        answer = self.ask("ls", path, limit)
        if answer["end"] != "ok":
            return answer["end"]
        names, stats, kinds = [item[2:].decode() for item in decode(answer["names"]).split(b"\0")[:-1]], decode(answer["stats"]).decode().split("\n")[:-1], answer["kinds"].decode()
        if not len(names) == len(stats) == len(kinds):
            raise AssertionError("inconsistent listing")
        return {name: (kind, *stat.split()) for name, kind, stat in zip(names, kinds, stats)}

    def find(self, path, pattern, limit=500):
        answer = self.ask("find", path, limit, encode(pattern))
        if answer["end"] != "ok":
            return answer["end"]
        names = [item.decode() for item in decode(answer["names"]).split(b"\0")[:-1]]
        return dict(zip(names, answer["kinds"].decode()))

    def upload(self, folder, name, blob, mode="new", as_name=None, part=262144):
        answer, encoded = self.ask("new", folder, encode(name)), encode(blob).encode()
        if answer["end"] != "ok":
            return answer
        for offset in range(0, len(encoded), part):
            answer = self.ask("part", "/", len(encoded[offset:offset + part]), data=encoded[offset:offset + part])
            if answer["end"] != "ok":
                return answer
        self.checksum = self.ask("check")["sum"]
        return self.ask("save", "/", encode(as_name or name), mode)

    def download(self, path, part=262144):
        received = b""
        while True:
            answer = self.ask("read", path, part, len(received) // part)
            if answer["end"] != "ok":
                return answer["end"]
            chunk = decode(answer["data"])
            received += chunk
            if len(chunk) < part:
                return received

    def quit(self):
        with suppress(OSError):
            self.put(b"q quit\n")
        with suppress(OSError):
            while os.read(self.fd, 65536):
                pass
        os.close(self.fd)
        os.waitpid(self.pid, 0)


class Machine:
    def __init__(self, name, image=None, outer=("sh", "-c"), user=None, mounts=False):
        self.name, self.image, self.outer, self.user = name, image, list(outer), user
        self.container = self.host = None
        if image:
            options = ["docker", "run", "-d", "--rm", "--init"]
            options += ["--tmpfs", "/small:size=300k,mode=777"]
            if mounts:
                options += self.mount_options()
            options += ["--entrypoint", "sleep", image, "3000"]
            self.container = subprocess.run(options, capture_output=True, text=True, check=True).stdout.strip()

    def mount_options(self):
        self.host = tempfile.mkdtemp(dir=os.environ.get("XUM_SCRATCH_DIR", ROOT))
        Path(self.host, "inner").write_text("x\n")
        os.chmod(self.host, 0o755)
        return [
            "--tmpfs", "/m/tm",
            "-v", f"{self.host}:/m/bi nd",
            "-v", f"{self.host}:/m/back\\slash",
            "-v", f"{self.host}:/m/a/b/c",
        ]

    def shell(self, command, root=False):
        if not self.image:
            return subprocess.run(["sh", "-c", command], capture_output=True, text=True, check=True).stdout.strip()
        user = ["-u", "root"] if root or not self.user else ["-u", self.user]
        return subprocess.run(["docker", "exec", *user, self.container, "sh", "-c", command], capture_output=True, text=True, check=True).stdout.strip()

    def session(self, script="browse", env=(), folder=None, nonce=None):
        if not self.image:
            return Session(self.outer, script, nonce, env, folder, True)
        user, directory = (["-u", self.user] if self.user else []), (["-w", folder] if folder else [])
        environment = [item for value in env for item in ("-e", value)]
        argv = ["docker", "exec", "-it", *user, *directory, *environment, self.container, *self.outer]
        return Session(argv, script, nonce=nonce)

    def kill(self, session):
        if not self.image:
            os.killpg(session.pid, signal.SIGHUP)
            os.kill(session.pid, signal.SIGKILL)
            return
        pattern = f" sh [{session.nonce[0]}]{session.nonce[1:]} "
        command = f"""for process in /proc/[0-9]*
do
  tr "\\\\0" " " < "$process/cmdline" 2>/dev/null | grep -q "{pattern}" &&
    kill -s HUP -- -${{process#/proc/}} &&
    kill -s KILL ${{process#/proc/}} &&
    echo hup
done
true"""
        self.shell(command)

    def stop(self):
        if self.container:
            subprocess.run(["docker", "kill", self.container], capture_output=True)
        if self.host:
            shutil.rmtree(self.host, ignore_errors=True)


class Behavior:
    image = None
    outer = ("sh", "-c")
    user = None
    mounts = True
    name = "this computer"

    @classmethod
    def setUpClass(cls):
        if cls.image:
            require_docker()
        cls.machine = Machine(cls.name, cls.image, cls.outer, cls.user, cls.mounts)
        cls.addClassCleanup(cls.machine.stop)

    def setUp(self):
        self.folder = self.machine.shell("mktemp -d")
        self.folder = self.machine.shell(f"cd -P {self.folder} && pwd")
        self.addCleanup(self.machine.shell, f"rm -rf -- {self.folder}")
        self.browse, self.change = self.open_session("browse"), self.open_session("change")

    def open_session(self, script="browse", **options):
        session = self.machine.session(script, **options)
        self.addCleanup(session.quit)
        return session

    def assert_end(self, session, operation, path, expected, *arguments):
        self.assertEqual(session.ask(operation, path, *arguments)["end"], expected)

    def make_tree(self):
        self.machine.shell(f"""mkdir -p {self.folder}/real/sub
cd {self.folder}
printf 'hi\\n' > real/keep
ln -s real dir
ln -s real/keep file
ln -s gone broken
mkfifo pipe
chmod 640 real/keep
""")

    def replace(self, name, mode="replace"):
        return self.open_session("change").upload(self.folder, name, b"zz", mode)["end"]

    def assert_home(self, session, target):
        while target != "/":
            parent, name = os.path.split(target)
            self.assert_end(session, "rm", parent, "home", encode(name))
            self.assert_end(session, "count", parent, "home", encode(name), 9)
            target = parent

    def test_odd_names(self):
        odd = ["a b", "-rf", "q'\"`$(touch pwned);x", "new\nline", "ends\n", "ünï.txt", ".hidden", "*", "back\\slash", "-", "tab\tx", "%s", "!x", "..a"]
        made, duplicate = [self.change.ask("mkdir", self.folder, encode(name))["end"] for name in odd], self.change.ask("mkdir", self.folder, encode("a b"))["end"]
        listed, removed = self.browse.entries(self.folder), [self.change.ask("rm", self.folder, encode(name))["end"] for name in odd]
        self.assertEqual((made, duplicate), (["ok"] * len(odd), "exists"))
        self.assertEqual((set(listed), {value[0] for value in listed.values()}, removed, self.browse.entries(self.folder)), (set(odd), {"d"}, ["ok"] * len(odd), {}))

    def test_refused_names(self):
        names = ["", ".", "..", "a/b", "/", "../x"]
        results = [self.change.ask(operation, self.folder, encode(name))["end"] for name in names for operation in ("rm", "mkdir", "new")]
        self.assertEqual(results, ["name"] * 18)

    def test_transfer(self):
        blob = os.urandom(1_000_000)
        answer, checksum = self.change.upload(self.folder, "bin", blob), self.change.checksum
        listed, mask = self.browse.entries(self.folder), int(self.machine.shell("umask"), 8)
        empty, temporary = self.change.upload(self.folder, "empty", b""), [name for name in self.browse.entries(self.folder) if name.startswith(".coder-")]
        self.assertEqual((answer["end"], self.browse.download(self.folder + "/bin"), self.browse.ask("sum", self.folder + "/bin")["sum"], listed["bin"][2], int(listed["bin"][1], 16) & 0o777), ("ok", blob, checksum, "1000000", 0o666 & ~mask))
        self.assertEqual((empty["end"], self.browse.download(self.folder + "/empty"), temporary), ("ok", b"", []))

    def test_replace(self):
        first, taken = self.change.upload(self.folder, "bin", b"old"), self.change.upload(self.folder, "bin", b"new")
        old, alias, alias_content = self.browse.download(self.folder + "/bin"), self.change.ask("save", "/", encode("bin (1)"), "new"), self.browse.download(self.folder + "/bin (1)")
        self.machine.shell(f"chmod 750 {self.folder}/bin")
        replaced, listed = self.change.upload(self.folder, "bin", b"new", "replace"), self.browse.entries(self.folder)
        self.assertEqual((first["end"], taken["end"], old, alias["end"], alias_content, replaced["end"], self.browse.download(self.folder + "/bin"), int(listed["bin"][1], 16) & 0o777), ("ok", "exists", b"old", "ok", b"new", "ok", b"new", 0o750))
        self.make_tree()
        expected = {"file": "link", "dir": "link", "broken": "link", "real": "exists", "pipe": "exists", "none": "gone"}
        replaced_results = [self.replace(name) for name in expected]
        new_results = [self.replace(name, "new") for name in ("dir", "broken", "file", "real")]
        self.assertEqual((replaced_results, new_results, self.machine.shell(f"cat {self.folder}/real/keep")), (list(expected.values()), ["exists"] * 4, "hi"))

    def test_kinds_and_reads(self):
        self.make_tree()
        listed, answer = self.browse.entries(self.folder), self.browse.ask("at", self.folder + "/file")
        expected = {"real": "d", "dir": "D", "file": "F", "broken": "O", "pipe": "o"}
        reads, missing, link = [self.browse.download(self.folder + "/" + name) for name in ("pipe", "broken", "none", "real")], self.browse.ask("at", self.folder + "/none")["end"], self.browse.ask("ls", self.folder + "/dir", 9)
        self.assertEqual(({name: listed[name][0] for name in expected}, answer["kinds"], decode(answer["target"]).split()[1]), (expected, b"F", b"3"))
        self.assertEqual((reads, missing, decode(link["pwd"]).decode()), (["failed", "gone", "gone", "failed"], "gone", self.folder + "/real"))

    def test_remove_paths(self):
        self.make_tree()
        self.machine.shell(f"printf x > {self.folder}/bin")
        cases = [(self.folder + "/dir", "keep"), (self.folder + "/real/../real", "keep"), (self.folder + "/", "bin"), (self.folder, "none"), (self.folder + "/none", "x"), ("real", "keep")]
        results, removed = [self.change.ask("rm", path, encode(name))["end"] for path, name in cases], [self.change.ask("rm", self.folder, encode(name))["end"] for name in ("dir", "file")]
        self.assertEqual((results, removed, self.machine.shell(f"cat {self.folder}/real/keep")), (["moved", "moved", "moved", "gone", "gone", "failed"], ["ok", "ok"], "hi"))

    def test_home(self):
        self.assert_home(self.change, self.change.home)
        if self.machine.image:
            session = self.open_session("change", folder=self.folder)
            self.assert_home(session, self.folder)

    def test_mounts(self):
        if not self.machine.image or self.machine.user not in (None, "root"):
            self.skipTest("mounts require a container as root")
        session = self.open_session("change")
        self.machine.shell("mkdir -p /m/bi", root=True)
        mounts = [("/", "m"), ("/m", "tm"), ("/m", "bi nd"), ("/m", "back\\slash"), ("/m", "a")]
        removed, counted = [session.ask("rm", path, encode(name))["end"] for path, name in mounts], [session.ask("count", path, encode(name), 9)["end"] for path, name in mounts]
        self.assertEqual((removed, counted), (["mount"] * 5, ["mount"] * 5))
        self.assert_end(session, "rm", "/m", "ok", encode("bi"))
        command = "cat '/m/bi nd/inner'\ncat '/m/back\\slash/inner'\ncat /m/a/b/c/inner\nls -d /m/tm"
        self.assertEqual(self.machine.shell(command), "x\nx\nx\n/m/tm")

    def test_search(self):
        self.machine.shell(f"""mkdir -p {self.folder}/s/deep/er
cd {self.folder}/s
touch 'Read me.txt' 'x[1].txt' x1.txt deep/er/README 'a*b' acb
""")
        path = self.folder + "/s"
        results = (self.browse.find(path, "*read*"), self.browse.find(path, "*x\\[1\\]*"), self.browse.find(path, "*a\\*b*"), self.browse.find(path, "*DEEP*"), self.browse.find(path, "*zzz*"), len(self.browse.find(path, "*", 3)), self.browse.find(self.folder + "/none", "*x*"))
        expected = ({"./Read me.txt": "f", "./deep/er/README": "f"}, {"./x[1].txt": "f"}, {"./a*b": "f"}, {"./deep": "d"}, {}, 3, "gone")
        self.assertEqual(results, expected)

    def test_many_entries(self):
        self.machine.shell(f"""mkdir {self.folder}/many
cd {self.folder}/many
index=0
while [ "$index" -lt 6000 ]
do
  : > "file-with-a-longer-name-$index"
  index=$((index + 1))
done
""")
        self.assertEqual(len(self.browse.entries(self.folder + "/many", 5001)), 5001)

    def test_browse_is_read_only(self):
        self.make_tree()
        before = self.browse.entries(self.folder)
        cases = (("rm", (encode("real"),)), ("mkdir", (encode("q"),)), ("serve", ()))
        results = [self.browse.ask(operation, self.folder, *arguments)["end"] for operation, arguments in cases]
        self.assertEqual((results, self.browse.entries(self.folder)), (["failed"] * 3, before))

    def test_count(self):
        self.make_tree()
        full, limited = self.change.ask("count", self.folder, encode("real"), 100), self.change.ask("count", self.folder, encode("real"), 2)
        self.assertEqual((full["end"], full["count"], limited["count"]), ("ok", b"2", b"1"))

    def test_killed_session(self):
        session = self.machine.session("change")
        started = session.ask("new", self.folder, encode("half"))
        command = f"cd {self.folder}\nls -l .coder-* | cut -c2-10 | tr -d '\\n'\necho"
        mode, first = self.machine.shell(command), session.ask("part", "/", 8, data=b"aGkgaGkh")
        self.assertEqual((started["end"], mode, first["end"]), ("ok", "rw-------", "ok"))
        session.send("part", "/", 100000)
        time.sleep(0.3)
        session.put(b"A" * 5000)
        time.sleep(0.3)
        self.machine.kill(session)
        session.quit()
        left, deadline = "not checked", time.time() + 10
        while time.time() < deadline:
            left = self.machine.shell(f"cd {self.folder} && ls -A | grep coder- || true")
            if not left:
                break
            time.sleep(0.25)
        self.assertEqual(left, "")

    def test_container_limits(self):
        if not self.machine.image:
            self.skipTest("container limits require a container")
        self.machine.shell("""mkdir -p /w/in/mnt '/w/a b' /w/ro /w/x
chmod 777 /w /w/in /w/x '/w/a b'
echo s > /w/ro/f
chmod 700 /w/x
chmod 444 /w/ro/f
""", root=True)
        change_session, read_session = self.open_session("change"), self.open_session("browse")
        if self.machine.user not in (None, "root"):
            self.assert_end(change_session, "rm", "/w", "failed", encode("ro"))
            self.assert_end(change_session, "mkdir", "/w/ro", "failed", encode("n"))
            self.assert_end(change_session, "mkdir", "/w/x", "denied", encode("n"))
            self.assertEqual(read_session.entries("/w/x"), "denied")
            self.assert_end(change_session, "new", "/w/ro", "denied", encode("n"))
            self.machine.shell("echo q > /w/in/r\nchmod 444 /w/in/r", root=True)
            answer = change_session.upload("/w/in", "r", b"1", "replace")
            self.assertEqual(answer["end"], "denied")
        full_session = self.open_session("change")
        answer = full_session.upload("/small", "big", os.urandom(900_000))
        self.assertEqual(answer["end"], "failed")
        self.assertIn("No space left", answer["why"])
        time.sleep(3)
        self.assertEqual(self.machine.shell("ls -A /small"), "")
        start_session = self.open_session("change", folder="/w/in/mnt")
        self.assertEqual(start_session.start, "/w/in/mnt")
        self.assert_end(start_session, "rm", "/w", "home", encode("in"))
        self.assert_end(start_session, "rm", "/", "home", encode("w"))
        blocked = self.open_session("browse", env=["CODER_AGENT_BLOCK_FILE_TRANSFER=1"])
        self.assertEqual((blocked.blocked, read_session.blocked), ("1", "false"))
        self.machine.shell("dd if=/dev/zero of=/w/in/g bs=1000 count=600 2>/dev/null\nchmod 666 /w/in/g", root=True)
        before = read_session.ask("at", "/w/in/g")
        read_session.ask("read", "/w/in/g", 262144, 0)
        self.machine.shell("echo more >> /w/in/g", root=True)
        self.assertNotEqual(read_session.ask("at", "/w/in/g")["stats"], before["stats"])


class ThisComputer(Behavior, unittest.TestCase):
    pass


class AlpineUser(Behavior, unittest.TestCase):
    name = "alpine user"
    image = "alpine:3"
    outer = ("ash", "-c")
    user = "guest"


class AlpineRoot(Behavior, unittest.TestCase):
    name = "alpine root"
    image = "alpine:3"


class BusyBox(Behavior, unittest.TestCase):
    name = "busybox"
    image = "busybox"


class Debian(Behavior, unittest.TestCase):
    name = "debian"
    image = "debian:stable-slim"
    outer = ("bash", "-c")
    user = "root"


class LoginShells(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        require_docker()
        cls.image = f"coder-files-login-{os.getpid()}"
        cls.addClassCleanup(subprocess.run, ["docker", "rmi", cls.image], capture_output=True)
        with tempfile.TemporaryDirectory() as directory:
            subprocess.run(["docker", "build", "--tag", cls.image, "--file", "-", "."], input=DOCKERFILE, text=True, capture_output=True, check=True, cwd=directory)

    def test_login_shells(self):
        for shell in ("fish", "tcsh", "zsh", "nu", "bash", "dash", "mksh"):
            with self.subTest(shell=shell):
                machine = Machine(shell, self.image, (shell, "-c"))
                try:
                    folder = machine.shell("mktemp -d")
                    browse, change = machine.session("browse"), machine.session("change")
                    self.assertTrue(browse.entries("/usr/bin"))
                    blob = os.urandom(200_000)
                    self.assertEqual(change.upload(folder, "payload", blob)["end"], "ok")
                    self.assertEqual(browse.download(folder + "/payload"), blob)
                    browse.quit()
                    change.quit()
                    machine.shell(f"rm -rf -- {folder}")
                finally:
                    machine.stop()


FIXTURE_TREE = """mkdir -p /work/app/src /work/app/empty
cd /work/app
printf 'hello\\n' > README.md
printf 'x' > "$(printf 'new\\nline')"
: > .hidden
: > 'a b'
: > ünï.txt
ln -s src source
ln -s README.md read
ln -s gone broken
mkfifo pipe
printf 'package main\\n' > src/main.go
chmod 755 README.md
mkdir -p /work/lost
for file in * .hidden src/main.go .
do
  touch -h -d '2026-01-02 03:04:05' "$file"
done
touch -d '2026-01-02 03:04:05' src README.md
"""
KIND_MAP = {"d": "folder", "f": "file", "o": "other"}


def fixture_entries(values):
    names, kinds, stats = [item.decode() for item in decode(values["names"]).split(b"\0")[:-1]], values["kinds"].decode(), [item.split() for item in decode(values["stats"]).decode().split("\n")[:-1]]
    return [
        {"name": name.removeprefix("./"), "kind": KIND_MAP[kind.lower()], "link": kind.isupper(), "size": int(stat[1]), "modified": int(stat[2])}
        for name, kind, stat in zip(names, kinds, stats)
    ]


def fixture_result(answers):
    values = {}
    for line in answers:
        fields = line.split(" ", 2)
        values[fields[1]] = (fields[2] if len(fields) > 2 else "").encode()
    ending = values["end"].decode().split(" ")
    result = {"end": ending[0]}
    if len(ending) > 1 and ending[1]:
        result["detail"] = decode(ending[1]).decode()
    if "pwd" in values:
        result["path"] = decode(values["pwd"]).decode()
    if "names" in values:
        result["entries"] = fixture_entries(values)
    if "target" in values:
        target = decode(values["target"]).split()
        result["target"] = {"size": int(target[1]), "modified": int(target[2])}
    if "data" in values:
        result["text"] = decode(values["data"]).decode()
    if "count" in values:
        result["count"] = int(values["count"])
    if "sum" in values:
        result["sum"] = values["sum"].decode()
    return result


def fixture_definitions():
    definitions = []
    for case in FIXTURE["cases"]:
        _, operation, encoded_path, *arguments = case["request"].split(" ")
        data = case.get("data")
        blob = data.encode() if data is not None else None
        path = decode(encoded_path).decode()
        definitions.append((case["case"], operation, path, tuple(arguments), blob))
    return definitions


def replay_case(session, definition, index):
    title, operation, path, arguments, data = definition
    session.counter = index
    request_id = session.send(operation, path, *arguments)
    request = " ".join([request_id, operation, encode(path), *arguments])
    answers = []
    while True:
        line = session.line().decode()
        if not line.startswith(request_id + " "):
            continue
        answers.append(line)
        fields = line.split(" ", 2)
        if len(fields) > 1 and fields[1] == "go" and data is not None:
            session.put(data)
        if len(fields) > 1 and fields[1] == "end":
            break
    actual = {"case": title, "request": request}
    if data is not None:
        actual["data"] = data.decode()
    actual["answer"] = answers
    actual["result"] = fixture_result(answers)
    return actual


class Fixture(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        require_docker()
        cls.machine = Machine("fixture", "alpine:3")
        cls.addClassCleanup(cls.machine.stop)

    def setUp(self):
        self.machine.shell(FIXTURE_TREE)

    def test_replay(self):
        nonce = FIXTURE["nonce"]
        definitions = fixture_definitions()
        browse, actual_cases = self.machine.session("browse", folder="/work/app", nonce=nonce), []
        for index, definition in enumerate(definitions[:11]):
            actual_cases.append(replay_case(browse, definition, index))
        browse.quit()
        change = self.machine.session("change", folder="/work/app", nonce=nonce)
        for index, definition in enumerate(definitions[11:], start=11):
            actual_cases.append(replay_case(change, definition, index))
        change.quit()
        if WRITE:
            document = {
                "nonce": nonce,
                "command": COMMAND,
                "load": browse.load_line,
                "ready": {"line": browse.ready_line, "home": browse.home, "folder": browse.start, "blockFileTransfer": browse.blocked},
                "missing": {"line": nonce + " missing stat", "tool": "stat"},
                "cases": actual_cases,
            }
            FIXTURE_PATH.write_text(json.dumps(document, indent=2, ensure_ascii=False) + "\n")
        else:
            self.assertEqual(actual_cases, FIXTURE["cases"])


if __name__ == "__main__":
    if WRITE:
        sys.argv.remove("--write")
    unittest.main()

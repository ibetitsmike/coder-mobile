import base64
from contextlib import suppress
import json
import os
import pty
import select
import secrets
import shlex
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
RUN apk add --no-cache fish tcsh zsh nushell bash dash mksh
RUN mkdir -p /root/.config/fish /root/.config/nushell
RUN echo 'echo hello from fish; set -x LC_ALL C' > /root/.config/fish/config.fish
RUN echo 'echo hello from tcsh' > /root/.tcshrc
RUN echo 'echo hello from zsh' > /root/.zshenv
RUN echo 'print hello' > /root/.config/nushell/env.nu
"""


def encode(value):
    if isinstance(value, str):
        value = value.encode()
    return base64.b64encode(value).decode()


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
    def __init__(
        self, argv, script="browse", nonce=None, env=(), folder=None,
        local=False, home=None,
    ):
        if local and not home:
            raise ValueError("local sessions require a temporary home")
        self.nonce = nonce or secrets.token_hex(8)
        source = (SCRIPTS / "common.sh").read_bytes()
        source += (SCRIPTS / f"{script}.sh").read_bytes()
        command = COMMAND.format(nonce=self.nonce, length=len(source))
        forked = pty.fork()
        self.pid = forked[0]
        self.fd = forked[1]
        if self.pid == 0:
            if local:
                for item in env:
                    parts = item.split("=", 1)
                    os.environ[parts[0]] = parts[1]
                os.environ["HOME"] = home
                if folder:
                    os.chdir(folder)
            os.execvp(argv[0], list(argv) + [command])
        self.buffer = b""
        self.counter = 0
        self.load_line = self.until("load").decode()
        self.put(source)
        self.ready_line = self.until("ready").decode()
        fields = self.ready_line.encode().split(b" ")[2:5]
        self.home = decode(fields[0]).decode()
        self.start = decode(fields[1]).decode()
        self.blocked = decode(fields[2]).decode()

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
            ready = select.select([self.fd], [], [], 25)[0]
            if not ready:
                raise TimeoutError("timeout " + repr(self.buffer[-300:]))
            chunk = os.read(self.fd, 65536)
            if not chunk:
                raise RuntimeError("closed " + repr(self.buffer[-300:]))
            self.buffer += chunk
        parts = self.buffer.split(b"\n", 1)
        line = parts[0]
        self.buffer = parts[1]
        return line.strip(b"\r")

    def send(self, operation, path="/", *arguments):
        self.counter += 1
        request_id = f"{self.nonce}-{self.counter}"
        fields = [request_id, operation, encode(path)]
        fields.extend(map(str, arguments))
        self.put((" ".join(fields) + "\n").encode())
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
                answer["end"] = ending[0].decode()
                answer["why"] = (
                    decode(ending[1]).decode() if len(ending) > 1 else ""
                )
                return answer
            answer[key] = value

    def raw_entries(self, path, limit=5001):
        answer = self.ask("ls", path, limit)
        if answer["end"] != "ok":
            return answer["end"]
        raw_names = decode(answer["names"]).split(b"\0")[:-1]
        stats = decode(answer["stats"]).decode().split("\n")[:-1]
        kinds = answer["kinds"].decode()
        if not len(raw_names) == len(stats) == len(kinds):
            raise AssertionError("inconsistent listing")
        entries = []
        for index in range(len(raw_names)):
            raw_name = raw_names[index]
            entries.append({
                "bytes": raw_name,
                "name": raw_name.decode(errors="replace"),
                "kind": kinds[index],
                "stat": stats[index].split(),
            })
        return entries

    def entries(self, path, limit=5001):
        raw = self.raw_entries(path, limit)
        if isinstance(raw, str):
            return raw
        result = {}
        for item in raw:
            name = item["name"].removeprefix("./")
            result[name] = (item["kind"], *item["stat"])
        return result

    def find(self, path, pattern, limit=500):
        answer = self.ask("find", path, limit, encode(pattern))
        if answer["end"] != "ok":
            return answer["end"]
        raw_names = decode(answer["names"]).split(b"\0")[:-1]
        names = [item.decode(errors="replace") for item in raw_names]
        return dict(zip(names, answer["kinds"].decode()))

    def upload(self, folder, name, blob, mode="new", as_name=None, part=262144):
        answer = self.ask("new", folder, encode(name))
        if answer["end"] != "ok":
            return answer
        encoded = encode(blob).encode()
        for offset in range(0, len(encoded), part):
            chunk = encoded[offset:offset + part]
            answer = self.ask("part", "/", len(chunk), data=chunk)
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
        with suppress(OSError):
            os.close(self.fd)
        with suppress(OSError):
            os.waitpid(self.pid, 0)


class Machine:
    def __init__(self, name, image=None, outer=("sh", "-c"), user=None, mounts=False):
        self.name = name
        self.image = image
        self.outer = list(outer)
        self.user = user
        self.container = None
        self.host = None
        self.temporary = None
        self.home = None
        if image:
            options = ["docker", "run", "-d", "--rm", "--init"]
            options += ["--tmpfs", "/small:size=300k,mode=777"]
            if mounts:
                options += self.mount_options()
            options += ["--entrypoint", "sleep", image, "3000"]
            result = subprocess.run(
                options, capture_output=True, text=True, check=True,
            )
            self.container = result.stdout.strip()
        else:
            self.temporary = os.path.realpath(tempfile.mkdtemp())
            self.home = Path(self.temporary, "users", "me")
            self.home.mkdir(parents=True)

    def mount_options(self):
        self.host = tempfile.mkdtemp(dir=os.environ.get("XUM_SCRATCH_DIR", ROOT))
        Path(self.host, "inner").write_text("x\n")
        os.chmod(self.host, 0o755)
        return [
            "--tmpfs", "/m/tm",
            "-v", f"{self.host}:/m/bi nd",
            "-v", f"{self.host}:/m/back\\slash",
            "-v", f"{self.host}:/m/new\nline\n",
            "-v", f"{self.host}:/m/a/b/c",
        ]

    def shell(self, command, root=False):
        if not self.image:
            environment = os.environ.copy()
            environment["HOME"] = str(self.home)
            result = subprocess.run(
                ["sh", "-c", command], capture_output=True, text=True,
                check=True, cwd=str(self.home), env=environment,
            )
            return result.stdout.strip()
        user = ["-u", "root"] if root or not self.user else ["-u", self.user]
        result = subprocess.run(
            ["docker", "exec", *user, self.container, "sh", "-c", command],
            capture_output=True, text=True, check=True,
        )
        return result.stdout.strip()

    def session(self, script="browse", env=(), folder=None, nonce=None):
        if not self.image:
            directory = folder or str(self.home)
            return Session(
                self.outer, script, nonce, env, directory, True,
                home=str(self.home),
            )
        user = ["-u", self.user] if self.user else []
        directory = ["-w", folder] if folder else []
        environment = []
        for value in env:
            environment.append("-e")
            environment.append(value)
        argv = [
            "docker", "exec", "-it", *user, *directory, *environment,
            self.container, *self.outer,
        ]
        return Session(argv, script, nonce=nonce)

    def kill(self, session):
        if not self.image:
            os.killpg(session.pid, signal.SIGHUP)
            os.kill(session.pid, signal.SIGKILL)
            return
        pattern = f" coder-mobile-files [{session.nonce[0]}]{session.nonce[1:]} "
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
        if self.temporary:
            shutil.rmtree(self.temporary, ignore_errors=True)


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
        self.browse = self.open_session("browse")
        self.change = self.open_session("change")

    def open_session(self, script="browse", **options):
        session = self.machine.session(script, **options)
        self.addCleanup(session.quit)
        return session

    def assert_end(self, session, operation, path, expected, *arguments):
        answer = session.ask(operation, path, *arguments)
        self.assertEqual(answer["end"], expected)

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
        session = self.open_session("change")
        answer = session.upload(self.folder, name, b"zz", mode)
        return answer["end"]

    def assert_home(self, session, target, top="/"):
        while target != top:
            parent = os.path.dirname(target)
            name = os.path.basename(target)
            with self.subTest(name=name):
                self.assert_end(session, "rm", parent, "home", encode(name))
                self.assert_end(
                    session, "count", parent, "home", encode(name), 9,
                )
            target = parent

    def test_odd_names(self):
        odd = [
            "a b", "-rf", "q'\"`$(touch pwned);x", "new\nline", "ends\n",
            "ünï.txt", ".hidden", "*", "back\\slash", "-", "tab\tx",
            "%s", "!x", "..a",
        ]
        for name in odd:
            with self.subTest(name=name):
                answer = self.change.ask("mkdir", self.folder, encode(name))
                self.assertEqual(answer["end"], "ok")
        answer = self.change.ask("mkdir", self.folder, encode("a b"))
        self.assertEqual(answer["end"], "exists")
        listed = self.browse.entries(self.folder)
        self.assertEqual(set(listed), set(odd))
        self.assertEqual({value[0] for value in listed.values()}, {"d"})
        for name in odd:
            with self.subTest(name=name):
                self.assert_end(
                    self.change, "rm", self.folder, "ok", encode(name), "folder",
                )
        self.assertEqual(self.browse.entries(self.folder), {})

    def test_refused_names(self):
        names = ["", ".", "..", "a/b", "/", "../x"]
        for name in names:
            for operation in ("rm", "mkdir", "new"):
                with self.subTest(name=name, operation=operation):
                    self.assert_end(
                        self.change, operation, self.folder, "name", encode(name),
                    )

    def test_transfer(self):
        blob = os.urandom(1_000_000)
        answer = self.change.upload(self.folder, "bin", blob)
        self.assertEqual(answer["end"], "ok")
        self.assertEqual(self.browse.download(self.folder + "/bin"), blob)
        checksum = self.change.checksum
        self.assertEqual(
            self.browse.ask("sum", self.folder + "/bin")["sum"], checksum,
        )
        listed = self.browse.entries(self.folder)
        self.assertEqual(listed["bin"][2], "1000000")
        mask = int(self.machine.shell("umask"), 8)
        mode = int(listed["bin"][1], 16) & 0o777
        self.assertEqual(mode, 0o666 & ~mask)
        empty = self.change.upload(self.folder, "empty", b"")
        self.assertEqual(empty["end"], "ok")
        self.assertEqual(self.browse.download(self.folder + "/empty"), b"")
        temporary = [
            name for name in self.browse.entries(self.folder)
            if name.startswith(".coder-")
        ]
        self.assertEqual(temporary, [])

    def test_replace(self):
        first = self.change.upload(self.folder, "bin", b"old")
        self.assertEqual(first["end"], "ok")
        taken = self.change.upload(self.folder, "bin", b"new")
        self.assertEqual(taken["end"], "exists")
        old = self.browse.download(self.folder + "/bin")
        self.assertEqual(old, b"old")
        alias = self.change.ask("save", "/", encode("bin (1)"), "new")
        self.assertEqual(alias["end"], "ok")
        alias_content = self.browse.download(self.folder + "/bin (1)")
        self.assertEqual(alias_content, b"new")
        self.machine.shell(f"chmod 750 {self.folder}/bin")
        replaced = self.change.upload(self.folder, "bin", b"new", "replace")
        self.assertEqual(replaced["end"], "ok")
        self.assertEqual(self.browse.download(self.folder + "/bin"), b"new")
        listed = self.browse.entries(self.folder)
        mode = int(listed["bin"][1], 16) & 0o777
        self.assertEqual(mode, 0o750)
        self.make_tree()
        expected = {
            "file": "link", "dir": "link", "broken": "link",
            "real": "exists", "pipe": "exists", "none": "gone",
        }
        for name in expected:
            with self.subTest(name=name):
                self.assertEqual(self.replace(name), expected[name])
        for name in ("dir", "broken", "file", "real"):
            with self.subTest(name=name):
                self.assertEqual(self.replace(name, "new"), "exists")
        self.assertEqual(
            self.machine.shell(f"cat {self.folder}/real/keep"), "hi",
        )

    def test_kinds_and_reads(self):
        self.make_tree()
        listed = self.browse.entries(self.folder)
        answer = self.browse.ask("at", self.folder + "/file")
        expected = {
            "real": "d", "dir": "D", "file": "F",
            "broken": "O", "pipe": "o",
        }
        for name in expected:
            with self.subTest(name=name):
                self.assertEqual(listed[name][0], expected[name])
        self.assertEqual(answer["kinds"], b"F")
        target = decode(answer["target"]).split()
        self.assertEqual(target[1], b"3")
        read_expected = {
            "pipe": "failed", "broken": "gone",
            "none": "gone", "real": "failed",
        }
        for name in read_expected:
            with self.subTest(name=name):
                result = self.browse.download(self.folder + "/" + name)
                self.assertEqual(result, read_expected[name])
        missing = self.browse.ask("at", self.folder + "/none")
        self.assertEqual(missing["end"], "gone")
        link = self.browse.ask("ls", self.folder + "/dir", 9)
        self.assertEqual(decode(link["pwd"]).decode(), self.folder + "/real")

    def test_remove_paths(self):
        self.make_tree()
        self.machine.shell(f"printf x > {self.folder}/bin")
        cases = [
            (self.folder + "/dir", "keep", "moved"),
            (self.folder + "/real/../real", "keep", "moved"),
            (self.folder + "/", "bin", "moved"),
            (self.folder, "none", "gone"),
            (self.folder + "/none", "x", "gone"),
            ("real", "keep", "failed"),
        ]
        for case in cases:
            path = case[0]
            name = case[1]
            expected = case[2]
            with self.subTest(name=name, path=path):
                self.assert_end(self.change, "rm", path, expected, encode(name))
        for name in ("dir", "file"):
            with self.subTest(name=name):
                self.assert_end(self.change, "rm", self.folder, "ok", encode(name))
        self.assertEqual(
            self.machine.shell(f"cat {self.folder}/real/keep"), "hi",
        )

    def test_remove_only_a_shown_folder(self):
        self.make_tree()
        for kind in ((), ("",), ("file",)):
            with self.subTest(kind=kind):
                self.assert_end(
                    self.change, "rm", self.folder, "failed", encode("real"), *kind,
                )
        self.assertEqual(
            self.machine.shell(f"cat {self.folder}/real/keep"), "hi",
        )
        for name in ("pipe", "broken"):
            with self.subTest(name=name):
                self.assert_end(self.change, "rm", self.folder, "ok", encode(name))
        for name in ("dir", "real"):
            with self.subTest(name=name):
                self.assert_end(
                    self.change, "rm", self.folder, "ok", encode(name), "folder",
                )
                self.assertEqual("real" in self.browse.entries(self.folder), name == "dir")

    def test_home(self):
        if not self.machine.image:
            self.assertTrue(
                Path(self.change.home).is_relative_to(self.machine.temporary)
            )
            self.assert_home(
                self.change, self.change.home, self.machine.temporary,
            )
        else:
            self.assert_home(self.change, self.change.home)
        if self.machine.image:
            session = self.open_session("change", folder=self.folder)
            self.assert_home(session, self.folder)

    def test_newlines_in_start_folder(self):
        up = self.folder + "/up\nper"
        start = up + "/start\n"
        self.machine.shell(f"mkdir -p {shlex.quote(start)}")
        browse = self.open_session("browse", folder=start)
        self.assertEqual(browse.start, start)
        self.assert_end(browse, "ls", start, "ok", 5001)

        change = self.open_session("change", folder=start)
        self.assertEqual(change.start, start)
        self.assert_end(change, "rm", up, "home", encode("start\n"))
        self.assert_end(change, "rm", self.folder, "home", encode("up\nper"))
        self.assertEqual(
            self.machine.shell(f"test -d {shlex.quote(start)} && echo yes"), "yes",
        )

    def test_newline_above_home(self):
        if not self.machine.image:
            self.skipTest("custom HOME requires a container")
        home = self.folder + "/up\nper/me"
        link = self.folder + "/link"
        self.machine.shell(
            f"mkdir -p {shlex.quote(home)} && "
            f"ln -s {shlex.quote(home)} {shlex.quote(link)}"
        )
        change = self.open_session("change", env=[f"HOME={link}"])
        self.assertEqual(change.home, link)
        self.assert_end(change, "rm", self.folder, "home", encode("up\nper"))
        self.assertEqual(
            self.machine.shell(f"test -d {shlex.quote(home)} && echo yes"), "yes",
        )

    def test_two_slashes(self):
        paths = ["/" + self.folder, "//"]
        for path in paths:
            for operation in ("rm", "mkdir", "new"):
                with self.subTest(name=operation, path=path):
                    self.assert_end(
                        self.change, operation, path, "failed", encode("zz"),
                    )
            with self.subTest(name="count", path=path):
                self.assert_end(
                    self.change, "count", path, "failed", encode("zz"), 9,
                )
            with self.subTest(name="ls", path=path):
                self.assert_end(self.browse, "ls", path, "failed", 5001)
        parent = os.path.dirname(self.change.home)
        name = os.path.basename(self.change.home)
        self.assert_end(
            self.change, "rm", "/" + parent, "failed", encode(name),
        )
        answer = self.browse.ask("at", self.change.home)
        self.assertEqual(answer["end"], "ok")

    def test_damaged_base64(self):
        self.machine.shell(f"mkdir -p {self.folder}/pro {self.folder}/project")
        answer = self.change.ask("rm", self.folder, "cHJv!!!!")
        self.assertEqual(answer["end"], "failed")
        listed = self.browse.entries(self.folder)
        self.assertIn("pro", listed)
        self.assertIn("project", listed)

    def test_names_are_bytes(self):
        if not self.machine.image:
            self.skipTest("this file system refuses non-UTF-8 names")
        self.machine.shell(
            f"cd {self.folder} && mkdir raw && "
            ": > \"$(printf 'raw/a\\377')\" && "
            ": > \"$(printf 'raw/a\\357\\277\\275')\""
        )
        raw_folder = self.folder + "/raw"
        listed = self.browse.raw_entries(raw_folder, 9)
        names = [item["bytes"] for item in listed]
        self.assertEqual(len(names), 2)
        expected = (b"./a\xff", b"./a\xef\xbf\xbd")
        for raw_name in expected:
            with self.subTest(name=raw_name):
                self.assertIn(raw_name, names)
        answer = self.change.ask("rm", raw_folder, encode(b"a\xff"))
        self.assertEqual(answer["end"], "ok")
        remaining = self.browse.raw_entries(raw_folder, 9)
        remaining_names = [item["bytes"] for item in remaining]
        self.assertEqual(remaining_names, [b"./a\xef\xbf\xbd"])

    def test_replace_drops_setuid(self):
        self.machine.shell(
            f"printf x > {self.folder}/suid\nchmod 4755 {self.folder}/suid"
        )
        answer = self.change.upload(self.folder, "suid", b"n", "replace")
        self.assertEqual(answer["end"], "ok")
        listed = self.browse.entries(self.folder)
        mode = int(listed["suid"][1], 16) & 0o7777
        self.assertEqual(mode, 0o755)

    def test_planted_upload_file(self):
        nonce = self.change.nonce
        pipe = f".coder-{nonce}.part"
        self.machine.shell(f"mkfifo {self.folder}/{pipe}")
        answer = self.change.upload(self.folder, "payload", b"ok")
        self.assertEqual(answer["end"], "ok")
        self.assertEqual(self.browse.download(self.folder + "/payload"), b"ok")

    def test_mounts(self):
        if not self.machine.image or self.machine.user not in (None, "root"):
            self.skipTest("mounts require a container as root")
        session = self.open_session("change")
        self.machine.shell("mkdir -p /m/bi", root=True)
        mounts = [
            ("/", "m"), ("/m", "tm"), ("/m", "bi nd"),
            ("/m", "back\\slash"),
            ("/m", "new\nline\n"),
            ("/m", "a"),
        ]
        for mount in mounts:
            path = mount[0]
            name = mount[1]
            with self.subTest(name=name, path=path):
                self.assert_end(session, "rm", path, "mount", encode(name))
                self.assert_end(session, "count", path, "mount", encode(name), 9)
        self.assert_end(session, "rm", "//m", "failed", encode("tm"))
        self.assert_end(session, "rm", "tm", "failed", encode("tm"))
        self.assert_end(session, "rm", "/m", "ok", encode("bi"), "folder")
        command = (
            "cat '/m/bi nd/inner'\ncat '/m/back\\slash/inner'\n"
            "cat /m/a/b/c/inner\ncat '/m/new\nline\n/inner'\nls -d /m/tm"
        )
        self.assertEqual(self.machine.shell(command), "x\nx\nx\nx\n/m/tm")

    def test_search(self):
        self.machine.shell(f"""mkdir -p {self.folder}/s/deep/er
cd {self.folder}/s
touch 'Read me.txt' 'x[1].txt' x1.txt deep/er/README 'a*b' acb
""")
        path = self.folder + "/s"
        cases = [
            ("*read*", {"./Read me.txt": "f", "./deep/er/README": "f"}),
            ("*x\\[1\\]*", {"./x[1].txt": "f"}),
            ("*a\\*b*", {"./a*b": "f"}),
            ("*DEEP*", {"./deep": "d"}),
            ("*zzz*", {}),
        ]
        for case in cases:
            pattern = case[0]
            expected = case[1]
            with self.subTest(name=pattern):
                self.assertEqual(self.browse.find(path, pattern), expected)
        self.assertEqual(len(self.browse.find(path, "*", 3)), 3)
        self.assertEqual(self.browse.find(self.folder + "/none", "*x*"), "gone")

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
        cases = [
            ("rm", (encode("real"),)),
            ("mkdir", (encode("q"),)),
            ("serve", ()),
        ]
        for case in cases:
            operation = case[0]
            arguments = case[1]
            with self.subTest(name=operation):
                self.assert_end(
                    self.browse, operation, self.folder, "failed", *arguments,
                )
        self.assertEqual(self.browse.entries(self.folder), before)

    def test_count(self):
        self.make_tree()
        full = self.change.ask("count", self.folder, encode("real"), 100)
        self.assertEqual(full["end"], "ok")
        self.assertEqual(full["count"], b"2")
        limited = self.change.ask("count", self.folder, encode("real"), 2)
        self.assertEqual(limited["count"], b"1")

    def test_killed_session(self):
        session = self.machine.session("change")
        started = session.ask("new", self.folder, encode("half"))
        self.assertEqual(started["end"], "ok")
        command = f"cd {self.folder}\nls -l .coder-upload-* | cut -c2-10 | tr -d '\\n'\necho"
        mode = self.machine.shell(command)
        first = session.ask("part", "/", 8, data=b"aGkgaGkh")
        self.assertEqual(mode, "rw-------")
        self.assertEqual(first["end"], "ok")
        session.send("part", "/", 100000)
        time.sleep(0.3)
        session.put(b"A" * 5000)
        time.sleep(0.3)
        self.machine.kill(session)
        session.quit()
        left = "not checked"
        deadline = time.time() + 10
        while time.time() < deadline:
            left = self.machine.shell(
                f"cd {self.folder} && ls -A | grep coder-upload || true"
            )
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
        change_session = self.open_session("change")
        read_session = self.open_session("browse")
        if self.machine.user not in (None, "root"):
            self.assert_end(
                change_session, "rm", "/w", "failed", encode("ro"), "folder",
            )
            self.assert_end(
                change_session, "mkdir", "/w/ro", "failed", encode("n"),
            )
            self.assert_end(
                change_session, "mkdir", "/w/x", "denied", encode("n"),
            )
            self.assertEqual(read_session.entries("/w/x"), "denied")
            self.assert_end(
                change_session, "new", "/w/ro", "denied", encode("n"),
            )
            self.machine.shell(
                "echo q > /w/in/r\nchmod 444 /w/in/r", root=True,
            )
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
        blocked = self.open_session(
            "browse", env=["CODER_AGENT_BLOCK_FILE_TRANSFER=1"],
        )
        self.assertEqual(blocked.blocked, "1")
        self.assertEqual(read_session.blocked, "false")
        self.machine.shell(
            "dd if=/dev/zero of=/w/in/g bs=1000 count=600 2>/dev/null\n"
            "chmod 666 /w/in/g", root=True,
        )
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


class DebianWithBash(Debian):
    name = "debian with bash"

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.machine.shell("ln -sf bash /bin/sh", root=True)


class LoginShells(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        require_docker()
        cls.image = f"coder-files-login-{os.getpid()}"
        cls.addClassCleanup(
            subprocess.run, ["docker", "rmi", cls.image], capture_output=True,
        )
        with tempfile.TemporaryDirectory() as directory:
            subprocess.run(
                [
                    "docker", "build", "--tag", cls.image, "--file", "-", ".",
                ],
                input=DOCKERFILE, text=True, capture_output=True, check=True,
                cwd=directory,
            )

    def test_login_shells(self):
        for shell in ("fish", "tcsh", "zsh", "nu", "bash", "dash", "mksh"):
            with self.subTest(name=shell):
                machine = Machine(shell, self.image, (shell, "-c"))
                browse = None
                change = None
                try:
                    folder = machine.shell("mktemp -d")
                    browse = machine.session("browse")
                    change = machine.session("change")
                    self.assertTrue(browse.entries("/usr/bin"))
                    blob = os.urandom(200_000)
                    answer = change.upload(folder, "payload", blob)
                    self.assertEqual(answer["end"], "ok")
                    self.assertEqual(
                        browse.download(folder + "/payload"), blob,
                    )
                    browse.quit()
                    change.quit()
                    machine.shell(f"rm -rf -- {folder}")
                finally:
                    if browse is not None:
                        browse.quit()
                    if change is not None:
                        change.quit()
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
mkdir -p /work/raw
cd /work/raw
: > "$(printf 'a\\377')"
: > "$(printf 'a\\357\\277\\275')"
touch -d '2026-01-02 03:04:05' *
"""
KIND_MAP = {"d": "folder", "f": "file", "o": "other"}


def fixture_entries(values):
    raw_names = decode(values["names"]).split(b"\0")[:-1]
    kinds = values["kinds"].decode()
    stats = decode(values["stats"]).decode().split("\n")[:-1]
    entries = []
    for index in range(len(raw_names)):
        raw_name = raw_names[index]
        name_bytes = raw_name.removeprefix(b"./")
        kind = kinds[index]
        stat = stats[index].split()
        entries.append({
            "name": name_bytes.decode(errors="replace"),
            "bytes": encode(name_bytes),
            "kind": KIND_MAP[kind.lower()],
            "link": kind.isupper(),
            "size": int(stat[1]),
            "modified": int(stat[2]),
        })
    return entries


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
        result["target"] = {
            "size": int(target[1]), "modified": int(target[2]),
        }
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
        request = case["request"].split(" ")
        operation = request[1]
        encoded_path = request[2]
        arguments = request[3:]
        data = case.get("data")
        blob = data.encode() if data is not None else None
        path = decode(encoded_path).decode()
        definitions.append({
            "title": case["case"],
            "operation": operation,
            "path": path,
            "arguments": arguments,
            "data": blob,
        })
    return definitions


def replay_case(session, definition, index):
    title = definition["title"]
    operation = definition["operation"]
    path = definition["path"]
    arguments = definition["arguments"]
    data = definition["data"]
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
        cls.actual_cases = [None] * len(fixture_definitions())
        cls.load_line = ""
        cls.ready_line = ""
        cls.home = ""
        cls.start = ""
        cls.blocked = ""

    @classmethod
    def tearDownClass(cls):
        if WRITE:
            document = {
                "nonce": FIXTURE["nonce"],
                "command": COMMAND,
                "load": cls.load_line,
                "ready": {
                    "line": cls.ready_line,
                    "home": cls.home,
                    "folder": cls.start,
                    "blockFileTransfer": cls.blocked,
                },
                "missing": {
                    "line": FIXTURE["nonce"] + " missing stat",
                    "tool": "stat",
                },
                "cases": cls.actual_cases,
            }
            FIXTURE_PATH.write_text(
                json.dumps(document, indent=2, ensure_ascii=False) + "\n"
            )

    def setUp(self):
        self.machine.shell("rm -rf /work")
        self.machine.shell(FIXTURE_TREE)

    def open_session(self, script):
        session = self.machine.session(
            script, folder="/work/app", nonce=FIXTURE["nonce"],
        )
        self.addCleanup(session.quit)
        cls = type(self)
        cls.load_line = session.load_line
        cls.ready_line = session.ready_line
        cls.home = session.home
        cls.start = session.start
        cls.blocked = session.blocked
        return session

    def replay(self, session, operations):
        definitions = fixture_definitions()
        for index in range(len(definitions)):
            definition = definitions[index]
            if definition["operation"] not in operations:
                continue
            title = definition["title"]
            with self.subTest(name=title):
                actual = replay_case(session, definition, index)
                if not WRITE:
                    self.assertEqual(actual, FIXTURE["cases"][index])
                self.actual_cases[index] = actual

    def test_ls(self):
        browse = self.open_session("browse")
        self.replay(browse, ["ls"])

    def test_find(self):
        browse = self.open_session("browse")
        self.replay(browse, ["find"])

    def test_at(self):
        browse = self.open_session("browse")
        self.replay(browse, ["at"])

    def test_read(self):
        browse = self.open_session("browse")
        self.replay(browse, ["read"])

    def test_sum(self):
        browse = self.open_session("browse")
        self.replay(browse, ["sum"])

    def test_count(self):
        change = self.open_session("change")
        self.replay(change, ["count"])

    def test_rm(self):
        change = self.open_session("change")
        self.replay(change, ["rm"])

    def test_mkdir(self):
        change = self.open_session("change")
        self.replay(change, ["mkdir"])

    def test_upload(self):
        change = self.open_session("change")
        self.replay(change, ["new", "part", "check", "save"])


if __name__ == "__main__":
    if WRITE:
        sys.argv.remove("--write")
    unittest.main()

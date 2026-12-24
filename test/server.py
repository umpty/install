import hashlib
import io
import socket
import sys
import tarfile
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LATEST = Path(sys.argv[2])
# Never listens, so that Windows refuses every connection to its port.
REFUSING = socket.socket()
REFUSING.bind(("127.0.0.1", 0))
ASKED: set[str] = set()
# A name from this list goes into a header, never the text of a request.
PROGRAMS = {name: name for name in ("tool", "other", "tool-half", "tampered", "foreign", "silent", "late")}


def program(tag: str, windows: bool) -> bytes:
    if windows:
        return Path("C:/Windows/System32/where.exe").read_bytes() + tag.encode()
    return f"#!/bin/sh\necho {tag}\n".encode()


def archive(name: str, tag: str, platform: str) -> bytes:
    top = f"{name}-{tag}-{platform}"
    windows = platform.startswith("windows")
    suffix = ".exe" if windows else ""
    programs = [f"{name}{suffix}"]
    if tag == "v1.0.0":
        programs.append(f"{name}-extra{suffix}")
    files = {entry: (program(tag, windows), 0o755) for entry in programs}
    files["README.md"] = (b"read me\n", 0o644)
    out = io.BytesIO()
    if windows:
        with zipfile.ZipFile(out, "w") as bundle:
            for entry, (data, _) in files.items():
                bundle.writestr(f"{top}/{entry}", data)
    else:
        with tarfile.open(fileobj=out, mode="w:gz", format=tarfile.USTAR_FORMAT) as bundle:
            directory = tarfile.TarInfo(top)
            directory.type, directory.mode = tarfile.DIRTYPE, 0o755
            bundle.addfile(directory)
            for entry, (data, mode) in files.items():
                info = tarfile.TarInfo(f"{top}/{entry}")
                info.size, info.mode = len(data), mode
                bundle.addfile(info, io.BytesIO(data))
    return out.getvalue()


PLATFORMS = ["linux-x86_64", "linux-aarch64", "macos-universal", "windows-x86_64"]
CACHE: dict[tuple[str, str, str], bytes] = {}


def cached(name: str, tag: str, platform: str) -> bytes:
    key = (name, tag, platform)
    if key not in CACHE:
        CACHE[key] = archive(*key)
    return CACHE[key]


def platforms() -> list[str]:
    return [entry for entry in PLATFORMS if entry.startswith("windows") == (sys.platform == "win32")]


class Handler(BaseHTTPRequestHandler):
    # HTTP/1.0 closes after every answer without saying so, and PowerShell 7 sends its next request on that connection.
    protocol_version = "HTTP/1.1"

    def do_GET(self) -> None:
        parts = self.path.strip("/").split("/")
        name = PROGRAMS.get(parts[0])
        first = self.path not in ASKED
        ASKED.add(self.path)
        if name is None:
            self.send_error(404)
        elif parts[1:3] == ["releases", "tag"]:
            self.answer(b"release page")
        elif name == "late" and first:
            self.send_error(404)
        elif name == "silent" and first:
            self.redirect(f"http://127.0.0.1:{REFUSING.getsockname()[1]}/")
        elif parts[1:] == ["releases", "latest"]:
            self.redirect(f"/{name}/releases/tag/{LATEST.read_text().strip()}")
        elif parts[1:3] == ["releases", "download"] and parts[4] == "checksums.txt":
            tag = parts[3]
            lines = []
            for platform in platforms():
                data = b"other" if name == "tampered" else cached(name, tag, platform)
                kind = "zip" if platform.startswith("windows") else "tar.gz"
                lines.append(f"{hashlib.sha256(data).hexdigest()}  {name}-{tag}-{platform}.{kind}\n")
            self.answer("".join(lines).encode())
        elif parts[1:3] == ["releases", "download"]:
            tag = parts[3]
            for platform in platforms():
                if parts[4].startswith(f"{name}-{tag}-{platform}."):
                    self.answer(cached(name, tag, platform))
                    return
            self.send_error(404)
        else:
            self.send_error(404)

    do_HEAD = do_GET

    def redirect(self, address: str) -> None:
        self.send_response(302)
        self.send_header("Location", address)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def answer(self, data: bytes) -> None:
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command == "GET":
            self.wfile.write(data)

    def log_message(self, *_: object) -> None:
        pass


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()

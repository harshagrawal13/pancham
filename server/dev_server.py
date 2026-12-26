#!/usr/bin/env python3
"""Pancham Dev's own server: the whole backend on this Mac, on fixed ports, keeping its songs between runs.
Never kamaji. `scripts/dev` runs it; dev_stack.py is the throwaway one the tests use.

  python3 server/dev_server.py FOLDER

keeps the database and the sign-ins in FOLDER and runs until it is stopped. The first run adds the songs in
Examples/. Every run applies the migrations of this checkout. Nobody is emailed: the code is always 123456.
"""

import shutil
import signal
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE / "tests"))
import auth as A  # noqa: E402
import server as S  # noqa: E402
import stack  # noqa: E402
from import_notations import import_folder  # noqa: E402

AUTH_PORT, REST_PORT = 18005, 13004        # `Edition` in ServerConfig.swift has the same two
ME, ADMIN, CODE = "me@pancham.test", "admin@pancham.test", "123456"
ALLOWED = [ME, "friend@pancham.test"]


class DevAuth(A.Auth):
    """Sign-in with one code that always works. Only for a server that nothing outside this Mac can reach."""

    def issue_code(self, raw_email, now=None, by_hand=False):
        email = A.normalize_email(raw_email)
        if not self.is_allowed(email):
            raise A.AuthError(403, "email_not_allowed", "Pancham Dev only knows " + ", ".join(sorted(self.allowed)))
        return email, CODE

    def verify_code(self, raw_email, code, now=None):
        email, right = self.issue_code(raw_email)
        if str(code or "").strip() != right:
            raise A.AuthError(403, "otp_expired", f"The code is always {CODE} here.")
        with self.lock:
            return self._start_session(email, time.time())


class DevServer:
    def __init__(self, folder, auth_port=AUTH_PORT, rest_port=REST_PORT):
        self.folder, self.auth_port, self.rest_port = Path(folder), auth_port, rest_port

    def start(self):
        self.folder.mkdir(parents=True, exist_ok=True)
        database, ready = self.folder / "postgres", self.folder / "ready"
        # Claim the port first, so that a second copy stops here and can't touch the first one's database.
        self.httpd = S.LocalServer(("127.0.0.1", self.auth_port), None)
        self.auth = self.pg = None
        try:
            if not ready.exists():            # the first run, or one that was interrupted: begin again
                shutil.rmtree(database, ignore_errors=True)
            self.auth = DevAuth(str(self.folder / "auth.sqlite"), stack.SECRET, allowed_emails=ALLOWED,
                                admin_emails=[ADMIN])
            self.pg = stack.Stack(data=database, rest_port=self.rest_port).start()
            if not ready.exists():
                token = self.auth.verify_code(ME, CODE)["access_token"]
                _, _, failed = import_folder(f"http://127.0.0.1:{self.pg.rest_port}", token, HERE.parent / "Examples")
                if failed:
                    raise RuntimeError("couldn't add the sample songs")
                ready.touch()
            self.httpd.RequestHandlerClass = S.make_handler(self.auth, send_email=lambda *_: True, log=print)
            threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        except BaseException:
            self.stop(serving=False)
            raise
        return self

    def stop(self, serving=True):
        if serving:
            self.httpd.shutdown()
        self.httpd.server_close()
        if self.auth:
            self.auth.close()
        if self.pg:
            self.pg.stop()


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    if not stack.available():
        sys.exit("needs postgresql@18, postgrest and dbmate: brew install postgresql@18 postgrest dbmate")
    done = threading.Event()
    for s in (signal.SIGTERM, signal.SIGINT):
        signal.signal(s, lambda *_: done.set())
    try:
        server = DevServer(sys.argv[1]).start()
    except OSError as e:
        sys.exit(f"couldn't start: {e} (is Pancham Dev's server already running?)")
    print(f"Pancham Dev's server is ready. Sign in as {ME} (or {ALLOWED[1]}, {ADMIN}) with the code {CODE}.", flush=True)
    done.wait()
    server.stop()


if __name__ == "__main__":
    main()

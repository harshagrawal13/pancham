"""Pancham Dev's server keeps its songs and sign-ins when it is stopped and started."""

import json
import sys
import tempfile
import unittest
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import dev_server as D  # noqa: E402
import stack  # noqa: E402


def post(server, path, body):
    req = urllib.request.Request(f"http://127.0.0.1:{server.auth_port}{path}", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read())


class DevAuthTests(unittest.TestCase):
    def test_the_same_code_always_works_and_only_for_the_known_emails(self):
        auth = D.DevAuth(":memory:", stack.SECRET, allowed_emails=D.ALLOWED, admin_emails=[D.ADMIN])
        self.addCleanup(auth.close)
        for _ in range(2):
            auth.issue_code(D.ME)
            self.assertFalse(auth.verify_code(D.ME, D.CODE)["user"]["admin"])
        self.assertTrue(auth.verify_code(D.ADMIN, D.CODE)["user"]["admin"])
        for email, code in ((D.ME, "000000"), ("stranger@pancham.test", D.CODE)):
            with self.assertRaises(D.A.AuthError):
                auth.verify_code(email, code)


@unittest.skipUnless(stack.available(), "needs postgresql@18, postgrest and dbmate")
class DevServerTests(unittest.TestCase):
    def test_songs_and_sign_ins_are_kept(self):
        with tempfile.TemporaryDirectory(prefix="pn dev ") as folder:         # a space, as in Application Support
            first = D.DevServer(folder, stack.free_port(), stack.free_port()).start()
            try:
                post(first, "/auth/v1/otp", {"email": D.ME})
                session = post(first, "/auth/v1/verify", {"email": D.ME, "token": D.CODE})
                docs = first.pg.rest("GET", "/docs", session["access_token"])[1]
                self.assertEqual({d["name"] for d in docs}, {"aaj-ibaadat", "sakhi-ae-ri"})
                d = docs[0]
                status, _ = first.pg.rest("POST", "/rpc/save_revision", session["access_token"], {
                    "p_doc": d["id"], "p_base": d["rev"], "p_name": d["name"], "p_folder": "", "p_deleted": True})
                self.assertEqual(status, 200)
                with self.assertRaises(OSError):                               # a second copy leaves the first alone
                    D.DevServer(folder, first.auth_port, first.rest_port).start()
                self.assertEqual(first.pg.rest("GET", "/docs?limit=1", session["access_token"])[0], 200)
            finally:
                first.stop()

            second = D.DevServer(folder, stack.free_port(), stack.free_port()).start()
            try:
                again = post(second, "/auth/v1/token?grant_type=refresh_token",
                             {"refresh_token": session["refresh_token"]})
                docs = second.pg.rest("GET", "/docs", again["access_token"])[1]
                self.assertEqual({x["name"]: x["deleted"] for x in docs},      # a deleted sample stays deleted
                                 {x: x == d["name"] for x in ("aaj-ibaadat", "sakhi-ae-ri")})
            finally:
                second.stop()


if __name__ == "__main__":
    unittest.main()

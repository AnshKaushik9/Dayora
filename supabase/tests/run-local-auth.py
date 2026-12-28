"""Real isolated GoTrue, Mailpit and Data API smoke tests. Never target hosted."""
import html
import json
import os
import re
import secrets
import subprocess
import sys
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from uuid import uuid4

from local_stack import CLI, STACKS, workdir

BASE = "http://127.0.0.1:55531"
MAIL = "http://127.0.0.1:55534"


def client_config():
    folder = workdir("auth")
    spec = json.loads((folder / "supabase/config.jsonc").read_text(encoding="utf-8"))
    if spec.get("project_id") != STACKS["auth"][0] or (folder / "supabase/.temp/project-ref").exists():
        raise RuntimeError("Unexpected local test target")
    call = subprocess.run(
        [str(CLI), "--workdir", str(folder), "status", "--output", "json"],
        text=True, capture_output=True, check=True, timeout=20,
    )
    config = json.loads(call.stdout)
    if config.get("API_URL") != BASE or config.get("MAILPIT_URL") != MAIL:
        raise RuntimeError("Local endpoint mismatch")
    return config


class Smoke:
    def __init__(self, config):
        self.key = config["PUBLISHABLE_KEY"]
        self.admin_key = config["SERVICE_ROLE_KEY"]

    def request(self, path, body=None, token=None, *, admin=False, mail=False, method=None):
        endpoint = MAIL if mail else BASE
        headers = {"Content-Type": "application/json"}
        if not mail:
            headers["apikey"] = self.admin_key if admin else self.key
        if token is not None or admin:
            headers["Authorization"] = "Bearer " + (self.admin_key if admin else token)
        if path.startswith("/rest/v1/"):
            headers["Content-Profile"] = "dayora_api"
        request = Request(endpoint + path,
                          data=None if body is None else json.dumps(body).encode(),
                          method=method, headers=headers)
        try:
            with urlopen(request, timeout=12) as response:
                return response.status, json.loads(response.read() or b"null")
        except HTTPError as exc:
            return exc.code, json.loads(exc.read() or b"null")

    def ok(self, path, body=None, token=None, **options):
        status, data = self.request(path, body, token, **options)
        if not 200 <= status < 300:
            code = data.get("error_code", data.get("code")) if isinstance(data, dict) else None
            raise AssertionError(f"{path.split('?')[0]} returned HTTP {status}, code {code}")
        return data

    def otp(self, address, subject):
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            messages = self.ok("/api/v1/messages", mail=True).get("messages", [])
            for item in messages:
                recipients = [entry["Address"] for entry in item.get("To", [])]
                if address in recipients and subject in item.get("Subject", ""):
                    content = self.ok("/api/v1/message/" + item["ID"], mail=True)
                    match = re.search(r'<strong>\s*([0-9]{6,10})\s*</strong>',
                                      html.unescape(content.get("HTML", "")))
                    if match:
                        return match.group(1)
            time.sleep(0.25)
        raise AssertionError("Expected an isolated email containing a verification code")

    def password(self, address, password):
        return self.ok("/auth/v1/token?grant_type=password", {"email": address, "password": password})

    def account(self):
        email = uuid4().hex + "@example.com"
        password = "Dayora-" + secrets.token_urlsafe(24) + "!-3"
        signup = self.ok("/auth/v1/signup", {"email": email, "password": password})
        assert not signup.get("access_token"), "Email confirmation must be enforced"
        denied, _ = self.request("/auth/v1/token?grant_type=password", {"email": email, "password": password})
        assert denied == 400, "Unconfirmed login unexpectedly admitted"
        verified = self.ok("/auth/v1/verify", {
            "email": email, "token": self.otp(email, "Verify your Dayora email"), "type": "signup"
        })
        assert verified.get("access_token"), "Confirmation must yield a real session"
        session = self.password(email, password)
        return email, password, session

    def rpc(self, name, token=None, **params):
        return self.ok("/rest/v1/rpc/" + name, params, token)

    def mutation(self, session, command, note, expected=None, body=None, op=None):
        return self.rpc("mutate", session["access_token"], p_op_id=op or str(uuid4()), p_epoch="1",
                        p_command=command, p_id=note, p_parent=None, p_expected=expected, p_body=body or {})

    def remove(self, account_id, token):
        # Isolated exercise of the database-side worker phases plus Auth admin deletion.
        req = str(uuid4())
        proof = secrets.token_urlsafe(32)
        for method, expected in (("deletion_begin", "fenced"), ("deletion_clear", "data_cleared")):
            args = {"p_account": account_id, "p_request": req}
            if method == "deletion_begin":
                args["p_capability"] = proof
            result = self.ok("/rest/v1/rpc/" + method, args, admin=True)
            assert result["status"] == expected
        assert self.rpc("sync_state", token)["status"] == "auth_required"
        self.ok("/auth/v1/admin/users/" + account_id, admin=True, method="DELETE")
        result = self.ok("/rest/v1/rpc/deletion_finish", {
            "p_account": account_id, "p_request": req
        }, admin=True)
        assert result["status"] == "completed"


def schedule_checks(smoke, account, other):
    token = account["access_token"]
    owner = account["user"]["id"]
    schedule = str(uuid4())
    op = str(uuid4())
    body = dict(type="reminder", title="Monthly", anchor="2030-01-31T09:00",
                zone="Europe/Zurich", enabled=True, repeat="MONTHLY", days=[])
    first = smoke.mutation(account, "schedule.save", schedule, body=body, op=op)
    assert first["status"] == "accepted"
    assert smoke.mutation(account, "schedule.save", schedule, body=body, op=op) == first
    assert smoke.rpc("get_entity", other["access_token"], p_kind="schedule",
                     p_id=schedule)["status"] == "unavailable"
    assert smoke.mutation(account, "schedule.save", schedule, "1",
                          {**body, "repeat": "DAILY"})["version"] == "2"
    assert smoke.mutation(account, "schedule.save", schedule, "1", body)["status"] == "conflict"
    event = str(uuid4())
    result = smoke.rpc("mutate", token, p_op_id=str(uuid4()), p_epoch="1",
                       p_command="occurrence.save", p_id=event, p_parent=schedule,
                       p_expected=None, p_body={"state": "completed", "at": 123, "target": 123})
    assert result["status"] == "accepted"
    page = smoke.rpc("snapshot_page", token, p_account=owner, p_epoch="1",
                     p_start=result["change_seq"], p_kind="occurrence")
    assert page["records"][0]["parent"] == schedule
    device, replacement = str(uuid4()), str(uuid4())
    for identity in (device, replacement):
        assert smoke.mutation(account, "device.save", identity, body={"active": True})["status"] == "accepted"
    assert smoke.mutation(account, "assignment.save", owner, body={"device": device})["version"] == "1"
    assert smoke.mutation(account, "assignment.save", owner, "1", {"device": replacement})["status"] == "rejected"
    assert smoke.mutation(account, "assignment.save", owner, "1",
                          {"device": replacement, "confirm_transfer": True})["version"] == "2"
    assert smoke.mutation(account, "schedule.delete", schedule, "2")["version"] == "3"
    assert smoke.mutation(account, "schedule.save", schedule, "3", body)["status"] == "terminal"
    print("PASS schedule edits, receipts, isolation, occurrence recovery, transfer and deletion")


def main():
    smoke = Smoke(client_config())
    a_email, a_password, a = smoke.account()
    _, _, b = smoke.account()
    aid, bid = a["user"]["id"], b["user"]["id"]
    try:
        print("PASS two registrations require Mailpit verification and then sign in", flush=True)
        for session in (a, b):
            admitted = smoke.rpc("establish_account", session["access_token"])
            assert admitted["account_id"] == session["user"]["id"]
        a = smoke.ok("/auth/v1/token?grant_type=refresh_token", {"refresh_token": a["refresh_token"]})
        assert a["user"]["id"] == aid

        schedule_checks(smoke, a, b)
        note, op = str(uuid4()), str(uuid4())
        accepted = smoke.mutation(a, "note.create", note, body={"title": "Local smoke note"}, op=op)
        assert accepted["status"] == "accepted"
        assert smoke.mutation(a, "note.create", note, body={"title": "Local smoke note"}, op=op) == accepted
        second = smoke.password(a_email, a_password)
        projection = smoke.rpc("get_entity", second["access_token"], p_kind="note", p_id=note)
        assert projection["value"]["title"] == "Local smoke note"
        assert smoke.rpc("get_entity", b["access_token"], p_kind="note", p_id=note)["status"] == "unavailable"
        assert smoke.rpc("pull", b["access_token"], p_account=aid, p_epoch="1", p_after="0")["status"] == "rejected"
        status, _ = smoke.request("/rest/v1/rpc/purge_expired_trash",
                                  {"p_account": aid}, b["access_token"])
        assert status in (401, 403, 404), "Ordinary user could reach worker"
        assert smoke.mutation(second, "note.update", note, "1", {"title": "Changed remotely"})["version"] == "2"
        assert smoke.mutation(a, "note.update", note, "1", {"body": "Stale draft"})["status"] == "conflict"
        print("PASS real refresh, second-session recovery, isolation, immutable receipt and conflicts", flush=True)

        assert smoke.mutation(second, "note.trash", note, "2")["version"] == "3"
        assert smoke.mutation(second, "note.restore", note, "3")["version"] == "4"
        assert smoke.mutation(second, "note.trash", note, "4")["version"] == "5"
        assert smoke.mutation(second, "note.purge", note, "5")["version"] == "6"
        assert smoke.mutation(second, "note.create", note)["status"] == "terminal"
        print("PASS authenticated Trash, restore, purge and retired-ID rejection", flush=True)

        smoke.ok("/auth/v1/recover", {"email": a_email})
        code = smoke.otp(a_email, "Reset your Dayora password")
        denied, _ = smoke.request("/auth/v1/verify", {"email": a_email, "token": "invalid", "type": "recovery"})
        assert denied >= 400
        reset = smoke.ok("/auth/v1/verify", {"email": a_email, "token": code, "type": "recovery"})
        changed = "NewDayora-" + secrets.token_urlsafe(24) + "!-4"
        smoke.ok("/auth/v1/user", {"password": changed}, reset["access_token"], method="PUT")
        assert smoke.password(a_email, changed)["user"]["id"] == aid
        denied, _ = smoke.request("/auth/v1/verify", {"email": a_email, "token": code, "type": "recovery"})
        assert denied >= 400
        print("PASS Mailpit password recovery, invalid code denial and one-use enforcement", flush=True)
    finally:
        smoke.remove(aid, a["access_token"])
        smoke.remove(bid, b["access_token"])
        print("PASS local-only worker fencing, stale-token denial and fixture cleanup", flush=True)



def edge_deletion():
    smoke = Smoke(client_config())
    _, _, session = smoke.account()
    owner = session["user"]["id"]
    auth = session["access_token"]
    smoke.rpc("establish_account", auth)
    request = {"action": "delete", "account": owner, "request": str(uuid4()),
               "capability": secrets.token_urlsafe(32)}
    endpoint = "/functions/v1/dayora-account-delete"
    denied, _ = smoke.request(endpoint, request)
    assert denied in (401, 403), f"Unauthenticated deletion returned HTTP {denied}"
    response = smoke.ok(endpoint, request, auth)
    assert response["status"] == "completed", response.get("status")
    check = smoke.ok(endpoint, {**request, "action": "status"})
    assert check["status"] == "completed"
    unavailable = smoke.ok(endpoint, {**request, "action": "status",
                                      "capability": secrets.token_urlsafe(32)})
    assert unavailable["status"] == "unavailable"
    assert smoke.rpc("sync_state", auth)["status"] == "auth_required"
    denied, _ = smoke.request("/functions/v1/dayora-maintenance", {"accounts": [owner]}, auth)
    assert denied in (401, 403), f"Ordinary maintenance unexpectedly returned HTTP {denied}"
    _, _, paused = smoke.account()
    paused_owner = paused["user"]["id"]
    paused_token = paused["access_token"]
    smoke.rpc("establish_account", paused_token)
    pending = {"action": "status", "account": paused_owner, "request": str(uuid4()),
               "capability": secrets.token_urlsafe(32)}
    assert smoke.ok(endpoint, pending)["status"] == "unavailable"
    assert smoke.rpc("sync_state", paused_token)["status"] == "accepted"
    fence = smoke.ok("/rest/v1/rpc/deletion_begin",
                     {"p_account": paused_owner, "p_request": pending["request"],
                      "p_capability": pending["capability"]}, admin=True)
    assert fence["status"] == "fenced"
    assert smoke.ok(endpoint, {**pending, "capability": secrets.token_urlsafe(32)})["status"] == "unavailable"
    assert smoke.ok(endpoint, pending)["status"] == "completed"
    assert smoke.rpc("sync_state", paused_token)["status"] == "auth_required"
    address, password, lost = smoke.account()
    lost_owner = lost["user"]["id"]
    lost_token = lost["access_token"]
    smoke.rpc("establish_account", lost_token)
    journal = {"action": "status", "account": lost_owner, "request": str(uuid4()),
               "capability": secrets.token_urlsafe(32)}
    assert smoke.ok(endpoint, journal)["status"] == "unavailable"
    # Simulate the initial request never reaching the worker. Reauthenticate
    # and send the original journal rather than creating a second request.
    reauth = smoke.password(address, password)["access_token"]
    assert smoke.ok(endpoint, {**journal, "action": "delete"}, reauth)["status"] == "completed"
    assert smoke.ok(endpoint, journal)["status"] == "completed"
    assert smoke.rpc("sync_state", lost_token)["status"] == "auth_required"
    print("PASS loss before deletion fence and same-request reauthorization")
    print("PASS local Edge deletion, fenced-job recovery, private status proof, stale-token denial and worker restriction")


def sessions():
    """Named sessions, ending them, and a recovery code that opens no data."""
    smoke = Smoke(client_config())
    email, password, a = smoke.account()
    _, _, b = smoke.account()
    owner, token = a["user"]["id"], a["access_token"]
    try:
        for session in (a, b):
            assert smoke.rpc("establish_account", session["access_token"])["status"] == "accepted"
        assert smoke.rpc("register_session", token, p_device=str(uuid4()), p_name="First",
                         p_kind="phone", p_os="Android", p_app="test")["status"] == "accepted"
        second = smoke.password(email, password)

        def choose(session, device, expected=None, account=owner):
            return smoke.mutation(session, "assignment.save", account, expected,
                                  {"device": device, "confirm_transfer": True})["status"]

        phones = [str(uuid4()) for _ in range(2)]
        for session, device in zip((a, second), phones):
            assert smoke.mutation(session, "device.save", device, body={"active": True})["status"] == "accepted"
        assert choose(a, phones[0]) == "accepted"
        # Each device chooses the other one, there and back.
        assert choose(a, phones[1], "1") == "accepted"
        assert choose(second, phones[0], "2") == "accepted"
        assert choose(b, phones[1], account=b["user"]["id"]) == "rejected"
        assert choose(b, phones[1], "3") in ("rejected", "conflict")
        listed = smoke.rpc("list_sessions", token)["sessions"]
        assert listed[0]["current"] and listed[0]["name"] == "First"
        # The sign-in, the second one, and the session of the registration code.
        assert len(listed) == 3 and sum(item["current"] for item in listed) == 1
        target = next(item["id"] for item in smoke.rpc("list_sessions", second["access_token"])["sessions"]
                      if item["current"])
        foreign = smoke.rpc("list_sessions", b["access_token"])["sessions"][0]["id"]
        assert smoke.rpc("revoke_session", token, p_session=foreign)["status"] == "not_found"
        assert smoke.rpc("revoke_session", token, p_session=target)["status"] == "accepted"
        assert smoke.rpc("sync_state", second["access_token"])["status"] == "auth_required"
        assert smoke.mutation(second, "note.create", str(uuid4()), body={"title": "x"})["status"] == "auth_required"
        assert choose(second, phones[1], "3") == "auth_required"
        chosen = smoke.rpc("get_entity", token, p_kind="assignment", p_id=owner, p_parent=None)["value"]
        assert chosen["device"] == phones[0] and chosen["version"] == "3"
        print("PASS alarms move both ways; an ended session and another account cannot move them", flush=True)
        renewed = smoke.ok("/auth/v1/token?grant_type=refresh_token", {"refresh_token": second["refresh_token"]})
        assert smoke.rpc("sync_state", renewed["access_token"])["status"] == "auth_required"
        assert smoke.rpc("session_state", renewed["access_token"])["status"] == "revoked"
        print("PASS sessions are named and listed; an ended one gets no data, also after a token refresh", flush=True)

        third = smoke.password(email, password)
        assert smoke.rpc("revoke_other_sessions", token)["status"] == "accepted"
        smoke.ok("/auth/v1/logout?scope=others", {}, token)
        denied, _ = smoke.request("/auth/v1/token?grant_type=refresh_token", {"refresh_token": third["refresh_token"]})
        assert denied == 400
        assert smoke.rpc("sync_state", third["access_token"])["status"] == "auth_required"
        assert smoke.rpc("sync_state", token)["status"] == "accepted"
        assert smoke.rpc("sync_state", b["access_token"])["status"] == "accepted"
        print("PASS all other sessions end in Supabase Auth too; this one and other accounts stay", flush=True)

        time.sleep(6)  # The code that confirmed the address counts for five seconds.
        smoke.ok("/auth/v1/recover", {"email": email})
        proof = smoke.ok("/auth/v1/verify", {"email": email, "type": "recovery",
                                             "token": smoke.otp(email, "Reset your Dayora password")})
        proof = smoke.ok("/auth/v1/token?grant_type=refresh_token", {"refresh_token": proof["refresh_token"]})
        for name in ("sync_state", "establish_account", "list_sessions"):
            assert smoke.rpc(name, proof["access_token"])["status"] == "auth_required", name
        changed = "NewDayora-" + secrets.token_urlsafe(24) + "!-4"
        smoke.ok("/auth/v1/user", {"password": changed}, proof["access_token"], method="PUT")
        assert smoke.rpc("sync_state", proof["access_token"])["status"] == "auth_required"
        assert smoke.rpc("sync_state", smoke.password(email, changed)["access_token"])["status"] == "accepted"
        print("PASS a recovery code sets a password and opens no data", flush=True)
    finally:
        admin = smoke.password(email, changed)["access_token"] if "changed" in locals() else token
        smoke.remove(owner, admin)
        smoke.remove(b["user"]["id"], b["access_token"])


def password_change():
    """A new password ends every session, also with tokens issued before."""
    smoke = Smoke(client_config())
    email, password, a = smoke.account()
    _, _, b = smoke.account()
    owner, token, changed = a["user"]["id"], a["access_token"], None
    try:
        for session in (a, b):
            assert smoke.rpc("establish_account", session["access_token"])["status"] == "accepted"
        note = str(uuid4())
        assert smoke.mutation(a, "note.create", note, body={"title": "Kept"})["status"] == "accepted"
        other = smoke.password(email, password)
        assert smoke.rpc("sync_state", other["access_token"])["status"] == "accepted"
        time.sleep(6)  # The code that confirmed the address counts for five seconds.
        smoke.ok("/auth/v1/recover", {"email": email})
        proof = smoke.ok("/auth/v1/verify", {"email": email, "type": "recovery",
                                             "token": smoke.otp(email, "Reset your Dayora password")})
        assert smoke.rpc("sync_state", token)["status"] == "accepted", "asking for a code ends nothing"
        # The same request comes from Settings and from Forgot password.
        changed = "NewDayora-" + secrets.token_urlsafe(24) + "!-5"
        smoke.ok("/auth/v1/user", {"password": changed}, proof["access_token"], method="PUT")
        for session in (a, other, proof):
            held = session["access_token"]
            for name in ("sync_state", "establish_account", "list_sessions", "register_session"):
                assert smoke.rpc(name, held)["status"] == "auth_required", name
            assert smoke.rpc("get_entity", held, p_kind="note", p_id=note, p_parent=None)["status"] == "auth_required"
            assert smoke.mutation(session, "note.create", str(uuid4()), body={"title": "x"})["status"] == "auth_required"
            assert smoke.rpc("session_state", held) == {"status": "revoked", "reason": "password"}
        smoke.ok("/auth/v1/logout?scope=global", {}, proof["access_token"])
        for session in (a, other, proof):
            denied, _ = smoke.request("/auth/v1/token?grant_type=refresh_token",
                                      {"refresh_token": session["refresh_token"]})
            assert denied == 400
        denied, _ = smoke.request("/auth/v1/token?grant_type=password", {"email": email, "password": password})
        assert denied == 400
        print("PASS a new password ends all three sessions, their access tokens and refresh tokens", flush=True)
        fresh = smoke.password(email, changed)
        kept = smoke.rpc("get_entity", fresh["access_token"], p_kind="note", p_id=note, p_parent=None)
        assert kept["value"]["title"] == "Kept"
        assert smoke.rpc("sync_state", b["access_token"])["status"] == "accepted"
        print("PASS signing in again finds all data; another account goes on", flush=True)
    finally:
        smoke.remove(owner, smoke.password(email, changed or password)["access_token"])
        smoke.remove(b["user"]["id"], b["access_token"])


def sign_in_email():
    """One email for each new device: Auth, database job, function and mail server.

    Needs the function container and the Vault entries, see docs/TESTING.md.
    """
    smoke = Smoke(client_config())
    subject = "New sign-in to your Dayora account"
    email, password, first = smoke.account()
    owner = first["user"]["id"]

    def register(session, proof, name, **more):
        assert smoke.rpc("register_session", session["access_token"], p_device=str(uuid4()), p_name=name,
                         p_kind="phone", p_os="Android 11", p_app="test", p_proof=proof, **more)["status"] == "accepted"

    def received():
        messages = smoke.ok("/api/v1/messages?limit=200", mail=True)["messages"]
        return [smoke.ok("/api/v1/message/" + item["ID"], mail=True) for item in messages
                if item["Subject"] == subject and item["To"][0]["Address"] == email]

    try:
        assert smoke.rpc("establish_account", first["access_token"])["status"] == "accepted"
        known, new = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        register(first, known, "First phone")
        register(smoke.password(email, password), known, "First phone")
        second = smoke.password(email, password)
        register(second, new, "Realme RMX2103", p_label="<b>evil.example/x</b>")
        assert smoke.rpc("sync_state", second["access_token"])["status"] == "accepted", "the email holds nothing up"
        deadline = time.monotonic() + 75
        while not received() and time.monotonic() < deadline:
            time.sleep(1)
        mail = received()
        assert len(mail) == 1, f"{len(mail)} emails"
        for part in (mail[0]["HTML"], mail[0]["Text"]):
            assert "Realme RMX2103" in part and "Android 11" in part and "Unavailable" in part
            assert "evil.example" not in part and "http" not in part
        assert mail[0]["Inline"][0]["ContentID"] == "logo"
        print("PASS a new device causes one email, a known device and the first one none", flush=True)
        renewed = smoke.ok("/auth/v1/token?grant_type=refresh_token", {"refresh_token": second["refresh_token"]})
        register(renewed, new, "Realme RMX2103")
        register(smoke.password(email, password), new, "Realme RMX2103")
        denied, _ = smoke.request("/functions/v1/dayora-sign-in-notice", {}, renewed["access_token"])
        assert denied == 403
        time.sleep(62)  # One more run of the job.
        assert len(received()) == 1
        print("PASS no second one after a refresh, a restart or another run; a signed-in user cannot start it", flush=True)
    finally:
        smoke.remove(owner, smoke.password(email, password)["access_token"])


def synchronization():
    """The app's own synchronization on several devices against the real server."""
    smoke = Smoke(client_config())
    email, password, first = smoke.account()
    _, _, other = smoke.account()
    for session in (first, other):
        assert smoke.rpc("establish_account", session["access_token"])["status"] == "accepted"
    try:
        sessions = [first] + [smoke.password(email, password) for _ in range(2)]
        setup = {
            "key": smoke.key,
            "owner": first["user"]["id"],
            "tokens": [session["access_token"] for session in sessions],
            "other": other["user"]["id"],
            "other_token": other["access_token"],
        }
        run = subprocess.run(
            [r"C:\flutter\bin\flutter.bat", "test", "--no-pub", "--reporter", "expanded", "test/live_sync_test.dart"],
            env={**os.environ, "DAYORA_LIVE_SYNC": json.dumps(setup)}, timeout=300,
        )
        assert run.returncode == 0, "the synchronization tests failed"
        print("PASS the app's synchronization on several devices", flush=True)
    finally:
        smoke.remove(first["user"]["id"], smoke.password(email, password)["access_token"])
        smoke.remove(other["user"]["id"], other["access_token"])


if __name__ == "__main__":
    runs = {"--edge": edge_deletion, "--sessions": sessions, "--password": password_change, "--notice": sign_in_email,
            "--sync": synchronization}
    next((run for flag, run in runs.items() if flag in sys.argv), main)()

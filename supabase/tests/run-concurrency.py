"""Local-only multi-connection PostgreSQL regression using Docker's bundled psql."""
import json
import queue
import subprocess
import threading
import time
import uuid

from local_stack import container

CONTAINER = container("check")
PSQL = ["docker", "exec", "-i", CONTAINER, "psql", "-XAt", "-v", "ON_ERROR_STOP=1", "-U", "postgres"]
PREFIX = "dayora23_" + uuid.uuid4().hex[:10]


def sql(statement):
    result = subprocess.run(PSQL, text=True, encoding="utf-8", input=statement,
                            capture_output=True, check=True, timeout=18)
    return result.stdout.strip()


class Connection:
    def __init__(self, name):
        self.name = PREFIX + "_" + name
        args = PSQL[:3] + ["-e", f"PGAPPNAME={self.name}"] + PSQL[3:]
        self.process = subprocess.Popen(args, text=True, encoding="utf-8", stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, bufsize=1)
        self.output = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            self.output.put(line.strip())
        self.output.put(None)

    def write(self, statement):
        self.process.stdin.write(statement + "\n")
        self.process.stdin.flush()

    def marker(self, marker):
        seen = []
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            line = self.output.get(timeout=max(0.1, deadline - time.monotonic()))
            if line is None:
                raise RuntimeError(f"{self.name} ended before {marker}: {seen}")
            if line == marker:
                return seen
            seen.append(line)
        raise TimeoutError(marker)

    def close(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            self.process.wait(timeout=18)


def identity(account):
    claims = json.dumps({"sub": str(account), "role": "authenticated"})
    return f"set role authenticated; set request.jwt.claims='{claims}';"


def mutation(op, note, title, expected=None):
    body = json.dumps({"title": title})
    command = "note.create" if expected is None else "note.update"
    version = expected if expected is not None else "null"
    return (f"select dayora_api.mutate('{op}',1,'{command}','{note}',null,"
            f"{version},'{body}'::jsonb);")


def wait_for_lock(connection):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if sql("select exists(select 1 from pg_stat_activity where "
               f"application_name='{connection.name}' and wait_event_type='Lock');") == "t":
            return
        time.sleep(0.2)
    raise AssertionError("Expected independent writer to wait on the account row lock")


def take_result(output):
    return next(json.loads(line) for line in output if line.startswith("{"))


def main():
    actual = subprocess.check_output(["docker", "inspect", "--format",
                                      "{{.Name}} {{.State.Running}}", CONTAINER], text=True).strip()
    if actual != f"/{CONTAINER} true":
        raise SystemExit("The pinned disposable Dayora local container is not running.")
    a, b, note, b_note, fresh, op_lost, op_retry = [uuid.uuid4() for _ in range(7)]
    connections = []
    try:
        sql(f"insert into auth.users(id,email,email_confirmed_at) values "
            f"('{a}','{a}@example.invalid',now()),('{b}','{b}@example.invalid',now());")
        for account in (a, b):
            assert take_result(sql(identity(account) + "select dayora_api.establish_account();")
                               .splitlines())["head"] == "1"
        first, second, other = [Connection(name) for name in ("first", "second", "other")]
        connections.extend([first, second, other])

        first.write(identity(a) + "begin;" + mutation(uuid.uuid4(), note, "original") + "\n\\echo held")
        assert take_result(first.marker("held"))["change_seq"] == "2"
        second.write(identity(a) + mutation(uuid.uuid4(), fresh, "independent note") + "\n\\echo after_wait")
        wait_for_lock(second)
        other.write(identity(b) + mutation(uuid.uuid4(), b_note, "other account") + "\n\\echo independent")
        assert take_result(other.marker("independent"))["change_seq"] == "2"
        first.write("commit;\n\\echo committed")
        first.marker("committed")
        assert take_result(second.marker("after_wait"))["change_seq"] == "3"
        print("PASS same account serializes while a different account commits independently")

        first.write("begin;" + mutation(op_lost, note, "first edit", 1) + "\n\\echo edit_held")
        accepted = take_result(first.marker("edit_held"))
        assert accepted["version"] == "2"
        second.write(mutation(op_retry, note, "stale edit", 1) + "\n\\echo conflict")
        wait_for_lock(second)
        first.write("commit;\n\\echo edit_committed")
        first.marker("edit_committed")
        assert take_result(second.marker("conflict")) == {"status": "conflict", "version": "2"}
        other.write(identity(a) + mutation(op_lost, note, "first edit", 1) + "\n\\echo receipt")
        assert take_result(other.marker("receipt")) == accepted
        print("PASS concurrent compare-and-set conflict and identical lost-ack replay")

        rolled_note, rolled_op = uuid.uuid4(), uuid.uuid4()
        first.write("begin;" + mutation(rolled_op, rolled_note, "rolled back") + "\n\\echo held_rollback")
        rolled = take_result(first.marker("held_rollback"))
        second.write(mutation(rolled_op, rolled_note, "retry after rollback") + "\n\\echo retried")
        wait_for_lock(second)
        first.write("rollback;\n\\echo rolled_back")
        first.marker("rolled_back")
        retried = take_result(second.marker("retried"))
        assert retried["version"] == "1" and retried["change_seq"] == rolled["change_seq"]
        result = take_result(sql(identity(a) +
            f"select dayora_api.pull('{a}',1,0,null,10);").splitlines())
        assert [group["seq"] for group in result["groups"]] == ["1", "2", "3", "4", "5"]
        print("PASS rollback releases operation identity and leaves no committed sequence gap")
        def relationship(command, label, parent=None, expected=None, body=None):
            key = f"'{parent}'" if parent else "null"
            revision = expected if expected is not None else "null"
            payload = json.dumps(body or {})
            return (f"select dayora_api.mutate('{uuid.uuid4()}',1,'{command}','{label}',"
                    f"{key},{revision},'{payload}'::jsonb);")

        label, later_label = uuid.uuid4(), uuid.uuid4()
        for active_label in (label, later_label):
            assert take_result(sql(identity(a) + relationship(
                "label.create", active_label, body={"name": str(active_label)[:8]})).splitlines()
            )["status"] == "accepted"
        assert take_result(sql(identity(b) + relationship(
            "label.create", label, body={"name": "Shared UUID in B"})).splitlines()
        )["status"] == "accepted"

        first.write("begin;" + relationship("membership.link", label, fresh) + "\n\\echo link_held")
        assert take_result(first.marker("link_held"))["status"] == "accepted"
        second.write(relationship("label.remove", label, expected=1) + "\n\\echo retired")
        wait_for_lock(second)
        first.write("commit;\n\\echo link_committed")
        first.marker("link_committed")
        assert take_result(second.marker("retired"))["status"] == "accepted"
        pair = take_result(sql(identity(a) + f"select dayora_api.get_entity('membership','{label}','{fresh}');")
                           .splitlines())["value"]
        assert pair["linked"] is False and pair["version"] == "2"
        foreign = take_result(sql(identity(b) + f"select dayora_api.get_entity('label','{label}');").splitlines())
        assert foreign["value"]["name"] == "Shared UUID in B"

        first.write("begin;" + relationship("label.remove", later_label, expected=1) + "\n\\echo retirement_held")
        assert take_result(first.marker("retirement_held"))["status"] == "accepted"
        second.write(relationship("membership.link", later_label, fresh) + "\n\\echo relink")
        wait_for_lock(second)
        first.write("commit;\n\\echo retirement_committed")
        first.marker("retirement_committed")
        assert take_result(second.marker("relink"))["status"] == "rejected"
        print("PASS both link/retirement commit orders and cross-account retirement isolation")

        def choose(device, expected):
            return relationship("assignment.save", a, expected=expected,
                                body={"device": str(device), "confirm_transfer": True})

        phones = [uuid.uuid4() for _ in range(3)]
        for phone in phones:
            assert take_result(sql(identity(a) + relationship("device.save", phone, body={"active": True}))
                               .splitlines())["status"] == "accepted"
        assert take_result(sql(identity(a) + choose(phones[0], None)).splitlines())["version"] == "1"
        first.write("begin;" + choose(phones[1], 1) + "\n\\echo transfer_held")
        assert take_result(first.marker("transfer_held"))["status"] == "accepted"
        second.write(choose(phones[2], 1) + "\n\\echo transfer_refused")
        wait_for_lock(second)
        first.write("commit;\n\\echo transfer_committed")
        first.marker("transfer_committed")
        assert take_result(second.marker("transfer_refused"))["status"] == "conflict"
        chosen = take_result(sql(identity(a) + f"select dayora_api.get_entity('assignment','{a}');").splitlines())["value"]
        assert chosen["device"] == str(phones[1]) and chosen["version"] == "2"
        print("PASS of two simultaneous alarm transfers exactly one is taken")
    finally:
        for connection in connections:
            connection.close()
        sql("begin;"
            f"delete from dayora_domain.labels where account_id in ('{a}','{b}');"
            f"delete from dayora_domain.notes where account_id in ('{a}','{b}');"
            f"delete from dayora_domain.profiles where account_id in ('{a}','{b}');"
            f"delete from dayora_domain.user_preferences where account_id in ('{a}','{b}');"
            f"delete from auth.users where id in ('{a}','{b}');"
            "commit;")


if __name__ == "__main__":
    main()

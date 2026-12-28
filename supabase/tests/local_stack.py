"""Local Supabase stacks for the tests. Nothing here reaches a hosted project.

    python supabase/tests/local_stack.py start auth    accounts, email and Data API
    python supabase/tests/local_stack.py start check   new, empty database
    python supabase/tests/local_stack.py functions     server functions for --edge and --notice
    python supabase/tests/local_stack.py stop auth|check

`auth` keeps its made-up accounts between runs. `check` is created again on
every start. Both are written to build/local from the files in supabase/.
"""
import json
from pathlib import Path
import secrets
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
CLI = ROOT / "tool/supabase-cli/node_modules/.bin" / ("supabase.cmd" if sys.platform == "win32" else "supabase")
STACKS = {"auth": ("dayora-auth-m2", 5553), "check": ("dayora-check", 5574)}


def workdir(name):
    return ROOT / "build/local" / name


def container(name):
    return "supabase_db_" + STACKS[name][0]


def cli(*args, **options):
    if not CLI.exists():
        raise SystemExit("Supabase CLI missing. Run: npm ci --prefix tool/supabase-cli")
    return subprocess.run([str(CLI), *args], check=True, **options)


def prepare(name):
    project, ports = STACKS[name]
    target = workdir(name) / "supabase"
    if (target / ".temp/project-ref").exists():
        raise SystemExit("This folder is linked to a hosted project. Stopping.")
    source = (ROOT / "supabase/config.jsonc").read_text(encoding="utf-8")
    config = json.loads("\n".join(line for line in source.splitlines() if not line.lstrip().startswith("//")))
    config["project_id"] = project
    config["api"]["port"] = ports * 10 + 1
    config["db"].update(port=ports * 10 + 2, shadow_port=ports * 10)
    config["local_smtp"]["port"] = ports * 10 + 4
    config["auth"]["site_url"] = f"http://127.0.0.1:{ports * 10 + 1}"
    # The tests ask for several codes in a row.
    config["auth"]["email"]["max_frequency"] = "1s"
    target.mkdir(parents=True, exist_ok=True)
    for part in ("migrations", "functions", "templates"):
        shutil.rmtree(target / part, ignore_errors=True)
        shutil.copytree(ROOT / "supabase" / part, target / part)
    (target / "config.jsonc").write_text(json.dumps(config, indent=2), encoding="utf-8")


def psql(name, text):
    return subprocess.run(
        ["docker", "exec", "-i", container(name), "psql", "-XqAt", "-U", "postgres", "-v", "ON_ERROR_STOP=1"],
        input=text, text=True, encoding="utf-8", capture_output=True, check=True,
    ).stdout


def start(name):
    prepare(name)
    if name == "check":
        cli("stop", "--workdir", str(workdir(name)), "--no-backup", capture_output=True)
    # The output lists the keys of the local stack.
    cli("start", "--workdir", str(workdir(name)), stdout=subprocess.DEVNULL)
    print(f"{name}: {psql(name, 'select count(*) from supabase_migrations.schema_migrations').strip()} migrations")


def functions():
    """Serves the functions with a key made for this run, until it is stopped."""
    prepare("auth")
    project = STACKS["auth"][0]
    key = secrets.token_urlsafe(32)
    env = workdir("auth") / "notice.env"
    env.write_text(
        f"DAYORA_NOTICE_KEY={key}\nDAYORA_SMTP_HOST=supabase_inbucket_{project}\nDAYORA_SMTP_PORT=1025\n"
        "DAYORA_SMTP_FROM=dayora@example.com\nDAYORA_SMTP_LOCAL=true\n", encoding="utf-8")
    address = f"http://supabase_kong_{project}:8000/functions/v1/dayora-sign-in-notice"
    psql("auth", "delete from vault.secrets where name like 'dayora_notice_%';"
                 f"select vault.create_secret('{address}', 'dayora_notice_url') is not null;"
                 f"select vault.create_secret('{key}', 'dayora_notice_key') is not null;")
    cli("functions", "serve", "--workdir", str(workdir("auth")), "--env-file", str(env))


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["start", ("auth" | "check") as chosen]:
            start(chosen)
        case ["stop", ("auth" | "check") as chosen]:
            cli("stop", "--workdir", str(workdir(chosen)), *(["--no-backup"] if chosen == "check" else []))
        case ["functions"]:
            functions()
        case _:
            raise SystemExit(__doc__)

"""Data quality checks. Each file in sql/checks/ is a query that returns the
rows that are wrong; no rows means the check passes."""
from dataclasses import dataclass

from psycopg.types.json import Jsonb

from .config import SQL


@dataclass
class Result:
    name: str
    severity: str
    description: str
    failing_rows: int
    sample: list


def _read(path) -> tuple[str, str, str]:
    lines = path.read_text().splitlines()
    severity = lines[0].removeprefix("-- severity:").strip()
    description = lines[1].removeprefix("--").strip()
    if severity not in ("error", "warn"):
        raise ValueError(f"{path.name}: first line must be '-- severity: error|warn'")
    return severity, description, "\n".join(lines[2:]).rstrip().rstrip(";")


def run_checks(conn) -> list[Result]:
    results = []
    for path in sorted((SQL / "checks").glob("*.sql")):
        severity, description, query = _read(path)
        count, sample = conn.execute(
            f"with failing as (\n{query}\n) "
            "select (select count(*) from failing), "
            "(select coalesce(jsonb_agg(to_jsonb(f)), '[]'::jsonb) "
            " from (select * from failing limit 5) f)"
        ).fetchone()
        results.append(Result(path.stem, severity, description, count, sample))
    return results


def record(ops_conn, run_id: int, results: list[Result]) -> None:
    for r in results:
        ops_conn.execute(
            "insert into ops.check_results values (%s, %s, %s, %s, %s, %s)",
            [run_id, r.name, r.severity, r.description, r.failing_rows, Jsonb(r.sample)],
        )

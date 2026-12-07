"""Runs the whole pipeline once:  python -m pipeline.run

  extract (sheet tabs, Goodreads export) -> load raw -> enrich -> transform + checks -> metrics

Exits 1 if an error-level check fails or a step raises, so the scheduled
job shows as failed.
"""
import os
import sys
import traceback

import psycopg

from . import checks, enrich, extract, load
from .config import SQL, load_env, require


def main() -> int:
    load_env()
    db_url = require("DATABASE_URL")
    # ops: autocommit, so the run log survives a rollback of the data.
    with psycopg.connect(db_url, autocommit=True) as ops, psycopg.connect(db_url) as work:
        ops.execute((SQL / "schema.sql").read_text())
        run_id = ops.execute(
            "insert into ops.pipeline_runs default values returning run_id").fetchone()[0]
        print(f"run {run_id}")

        def log(**cols):
            sets = ", ".join(f"{c} = %s" for c in cols)
            ops.execute(f"update ops.pipeline_runs set {sets} where run_id = %s",
                        [*cols.values(), run_id])

        try:
            sheet_id = os.environ.get("SHEET_ID", "")
            tracker = extract.parse_tracker(extract.read_tab(
                "TRACKER_CSV", sheet_id, os.environ.get("TRACKER_GID", "0")))
            tbr = extract.parse_tbr(extract.read_tab(
                "TBR_CSV", sheet_id, os.environ.get("TBR_GID", "")))
            # The Goodreads tab is optional: without it, page counts come from
            # Open Library alone and the Goodreads checks have nothing to flag.
            goodreads = []
            if os.environ.get("GOODREADS_CSV") or os.environ.get("GOODREADS_GID"):
                goodreads = extract.parse_goodreads(extract.read_tab(
                    "GOODREADS_CSV", sheet_id, os.environ.get("GOODREADS_GID", "")))
            log(tracker_rows=load.titled(tracker), tbr_rows=load.titled(tbr))
            print(f"extract: {load.titled(tracker)} tracker rows, {load.titled(tbr)} tbr rows, "
                  f"{load.titled(goodreads)} goodreads rows")

            load.load_raw(work, run_id, tracker, tbr, goodreads)
            work.commit()

            new_lookups = enrich.enrich(work)
            log(new_lookups=new_lookups)
            print(f"enrich: {new_lookups} new Open Library lookups")

            # Transform and checks share a transaction: bad data is rolled back.
            work.execute("select set_config('pipeline.run_id', %s, false)", [str(run_id)])
            work.execute((SQL / "transform.sql").read_text())
            results = checks.run_checks(work)
            checks.record(ops, run_id, results)

            failed = [r for r in results if r.failing_rows and r.severity == "error"]
            warned = [r for r in results if r.failing_rows and r.severity == "warn"]
            for r in results:
                mark = "ok  " if not r.failing_rows else r.severity.upper().ljust(5)
                print(f"  {mark} {r.name}: {r.failing_rows} row(s)")
                for row in r.sample if r.failing_rows else []:
                    print(f"         {row}")

            if failed:
                work.rollback()
                log(status="failed", checks_failed=len(failed), checks_warned=len(warned),
                    error="checks failed: " + ", ".join(r.name for r in failed))
                print("FAILED: clean.books left at its last good version")
            else:
                work.execute((SQL / "metrics.sql").read_text())
                clean_books = work.execute("select count(*) from clean.books").fetchone()[0]
                work.commit()
                log(status="success", checks_failed=0, checks_warned=len(warned),
                    clean_books=clean_books)
                print(f"success: {clean_books} books in clean.books")
            ops.execute("update ops.pipeline_runs set finished_at = now() where run_id = %s",
                        [run_id])
            return 1 if failed else 0
        except Exception as exc:
            work.rollback()
            traceback.print_exc()
            log(status="failed", error=f"{type(exc).__name__}: {exc}"[:500])
            ops.execute("update ops.pipeline_runs set finished_at = now() where run_id = %s",
                        [run_id])
            return 1


if __name__ == "__main__":
    sys.exit(main())

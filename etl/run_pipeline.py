"""
End-to-end pipeline for the PostgreSQL data warehouse.

Steps
    1. Ensure the 'datawarehouse' database and the bronze/silver/gold schemas exist.
    2. Create the bronze and silver tables and the two load procedures.
    3. Load the CSV files into bronze with COPY ... FROM STDIN (client-side,
       so the PostgreSQL server never needs read access to the files).
    4. CALL silver.load_silver() to clean and standardize the data.
    5. Create the gold views (star schema).
    6. Run the quality checks in 04_tests/ and fail if any 'error' check fails.

Every step logs its row counts and duration to the console and to
logs/pipeline.log.

Usage
    python etl/run_pipeline.py            # build or refresh the warehouse
    python etl/run_pipeline.py --reset    # drop and recreate the database first
"""

from __future__ import annotations

import argparse
import logging
import os
import re
import sys
import time
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

import psycopg2
from psycopg2 import sql
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "01_datasets"
SCRIPTS_DIR = ROOT / "03_scripts"
TESTS_DIR = ROOT / "04_tests"
LOG_DIR = ROOT / "logs"

SCHEMAS = ("bronze", "silver", "gold")

# bronze table -> source file (column order in each table matches the CSV header)
BRONZE_SOURCES = {
    "bronze.crm_cust_info": DATA_DIR / "source_crm" / "cust_info.csv",
    "bronze.crm_prd_info": DATA_DIR / "source_crm" / "prd_info.csv",
    "bronze.crm_sales_details": DATA_DIR / "source_crm" / "sales_details.csv",
    "bronze.erp_loc_a101": DATA_DIR / "source_erp" / "LOC_A101.csv",
    "bronze.erp_cust_az12": DATA_DIR / "source_erp" / "CUST_AZ12.csv",
    "bronze.erp_px_cat_g1v2": DATA_DIR / "source_erp" / "PX_CAT_G1V2.csv",
}

SILVER_TABLES = [t.replace("bronze.", "silver.") for t in BRONZE_SOURCES]
GOLD_VIEWS = ["gold.dim_customers", "gold.dim_products", "gold.fact_sales"]

log = logging.getLogger("pipeline")


# --------------------------------------------------------------------------- #
# Setup
# --------------------------------------------------------------------------- #
def setup_logging() -> None:
    LOG_DIR.mkdir(exist_ok=True)
    fmt = logging.Formatter("%(asctime)s | %(levelname)-7s | %(message)s", "%Y-%m-%d %H:%M:%S")
    console = logging.StreamHandler(sys.stdout)
    console.setFormatter(fmt)
    logfile = logging.FileHandler(LOG_DIR / "pipeline.log", encoding="utf-8")
    logfile.setFormatter(fmt)
    log.setLevel(logging.INFO)
    log.addHandler(console)
    log.addHandler(logfile)


@dataclass
class DbConfig:
    host: str
    port: int
    user: str
    password: str
    dbname: str
    maintenance_db: str

    @classmethod
    def from_env(cls) -> "DbConfig":
        load_dotenv(ROOT / ".env")
        missing = [k for k in ("PGUSER", "PGPASSWORD") if not os.getenv(k)]
        if missing:
            sys.exit(f"Missing {', '.join(missing)}: copy .env.example to .env and fill it in.")
        return cls(
            host=os.getenv("PGHOST", "localhost"),
            port=int(os.getenv("PGPORT", "5432")),
            user=os.environ["PGUSER"],
            password=os.environ["PGPASSWORD"],
            dbname=os.getenv("PGDATABASE", "datawarehouse"),
            maintenance_db=os.getenv("PG_MAINTENANCE_DB", "postgres"),
        )

    def connect(self, dbname: str | None = None):
        return psycopg2.connect(
            host=self.host,
            port=self.port,
            user=self.user,
            password=self.password,
            dbname=dbname or self.dbname,
            application_name="dwh_pipeline",
        )


@contextmanager
def step(name: str):
    """Log the start, end and duration of a pipeline step."""
    log.info("=" * 70)
    log.info("STEP: %s", name)
    start = time.perf_counter()
    try:
        yield
    except Exception:
        log.error("STEP FAILED: %s (after %.2fs)", name, time.perf_counter() - start)
        raise
    log.info("DONE: %s in %.2fs", name, time.perf_counter() - start)


def run_sql_file(conn, path: Path) -> None:
    """Execute a whole .sql file (several statements) in one round trip."""
    log.info("  running %s", path.relative_to(ROOT).as_posix())
    with conn.cursor() as cur:
        cur.execute(path.read_text(encoding="utf-8"))
    conn.commit()
    flush_notices(conn)


def row_count(cur, relation: str) -> int:
    schema, name = relation.split(".")
    cur.execute(sql.SQL("SELECT COUNT(*) FROM {}.{}").format(sql.Identifier(schema), sql.Identifier(name)))
    return cur.fetchone()[0]


def flush_notices(conn) -> None:
    """Forward RAISE NOTICE messages from the procedures to the log."""
    for notice in conn.notices:
        msg = notice.strip().removeprefix("NOTICE:").strip()
        if msg.endswith(("does not exist, skipping", "already exists, skipping")):  # harmless IF [NOT] EXISTS noise
            continue
        log.info("  [db] %s", msg)
    conn.notices.clear()


# --------------------------------------------------------------------------- #
# Steps
# --------------------------------------------------------------------------- #
def ensure_database(cfg: DbConfig, reset: bool) -> None:
    conn = cfg.connect(cfg.maintenance_db)
    conn.autocommit = True  # CREATE/DROP DATABASE cannot run inside a transaction
    try:
        with conn.cursor() as cur:
            db = sql.Identifier(cfg.dbname)
            if reset:
                log.info("  dropping database %s", cfg.dbname)
                cur.execute(sql.SQL("DROP DATABASE IF EXISTS {} WITH (FORCE)").format(db))
            cur.execute("SELECT 1 FROM pg_database WHERE datname = %s", (cfg.dbname,))
            if cur.fetchone():
                log.info("  database %s already exists", cfg.dbname)
            else:
                cur.execute(sql.SQL("CREATE DATABASE {}").format(db))
                log.info("  created database %s", cfg.dbname)
    finally:
        conn.close()


def create_schemas_and_objects(conn) -> None:
    with conn.cursor() as cur:
        for schema in SCHEMAS:
            cur.execute(sql.SQL("CREATE SCHEMA IF NOT EXISTS {}").format(sql.Identifier(schema)))
    conn.commit()
    log.info("  schemas ready: %s", ", ".join(SCHEMAS))
    for f in (
        SCRIPTS_DIR / "bronze" / "ddl_bronze.sql",
        SCRIPTS_DIR / "silver" / "ddl_silver.sql",  # drops gold views via CASCADE; recreated in step 5
        SCRIPTS_DIR / "bronze" / "proc_load_bronze.sql",
        SCRIPTS_DIR / "silver" / "proc_load_silver.sql",
    ):
        run_sql_file(conn, f)


def load_bronze(conn) -> None:
    total = 0
    with conn.cursor() as cur:
        for table, path in BRONZE_SOURCES.items():
            if not path.exists():
                raise FileNotFoundError(path)
            start = time.perf_counter()
            schema, name = table.split(".")
            target = sql.SQL("{}.{}").format(sql.Identifier(schema), sql.Identifier(name))
            cur.execute(sql.SQL("TRUNCATE TABLE {}").format(target))
            copy_stmt = sql.SQL(
                "COPY {} FROM STDIN WITH (FORMAT csv, HEADER true, DELIMITER ',', ENCODING 'UTF8')"
            ).format(target)
            with path.open("r", encoding="utf-8", newline="") as fh:
                cur.copy_expert(copy_stmt.as_string(conn), fh)
            rows = cur.rowcount
            total += rows
            log.info("  %-28s %8d rows  %6.2fs  <- %s", table, rows, time.perf_counter() - start,
                     path.relative_to(ROOT).as_posix())
    conn.commit()
    log.info("  bronze total: %d rows", total)


def load_silver(conn) -> None:
    with conn.cursor() as cur:
        cur.execute("CALL silver.load_silver()")
    conn.commit()
    flush_notices(conn)
    with conn.cursor() as cur:
        for table in SILVER_TABLES:
            log.info("  %-28s %8d rows", table, row_count(cur, table))


def create_gold(conn) -> None:
    run_sql_file(conn, SCRIPTS_DIR / "gold" / "ddl_gold.sql")
    with conn.cursor() as cur:
        for view in GOLD_VIEWS:
            log.info("  %-28s %8d rows", view, row_count(cur, view))


CHECK_RE = re.compile(r"^--\s*@check:\s*(?P<name>.+?)\s*$", re.MULTILINE)
SEVERITY_RE = re.compile(r"^--\s*@severity:\s*(?P<sev>error|warn)\s*$", re.MULTILINE | re.IGNORECASE)


def parse_checks(path: Path) -> list[tuple[str, str, str]]:
    """Split a checks file into (name, severity, sql) using the '-- @check:' markers."""
    text = path.read_text(encoding="utf-8")
    matches = list(CHECK_RE.finditer(text))
    checks = []
    for i, m in enumerate(matches):
        end = matches[i + 1].start() if i + 1 < len(matches) else len(text)
        body = text[m.end():end]
        sev = SEVERITY_RE.search(body)
        # drop comment lines (including section banners that follow the ';') -> one statement
        lines = [ln for ln in body.splitlines() if not ln.lstrip().startswith("--")]
        query = "\n".join(lines).strip().rstrip(";").strip()
        checks.append((m.group("name"), (sev.group("sev").lower() if sev else "error"), query))
    if not checks:
        raise ValueError(f"no '-- @check:' markers found in {path}")
    return checks


def run_quality_checks(conn) -> bool:
    errors = warnings = passed = 0
    with conn.cursor() as cur:
        for path in (TESTS_DIR / "quality_checks_silver.sql", TESTS_DIR / "quality_checks_gold.sql"):
            log.info("  -- %s", path.name)
            for name, severity, query in parse_checks(path):
                cur.execute(query)
                rows = cur.fetchall()
                if not rows:
                    passed += 1
                    log.info("  PASS  %s", name)
                    continue
                sample = ", ".join(str(r) for r in rows[:3]) + (" ..." if len(rows) > 3 else "")
                if severity == "warn":
                    warnings += 1
                    log.warning("  WARN  %s: %d row(s), e.g. %s", name, len(rows), sample)
                else:
                    errors += 1
                    log.error("  FAIL  %s: %d row(s), e.g. %s", name, len(rows), sample)
    conn.rollback()  # checks are read-only
    log.info("  checks: %d passed, %d warnings, %d failed", passed, warnings, errors)
    return errors == 0


# --------------------------------------------------------------------------- #
def main() -> int:
    parser = argparse.ArgumentParser(description="Build the PostgreSQL data warehouse end to end.")
    parser.add_argument("--reset", action="store_true", help="drop and recreate the database first")
    args = parser.parse_args()

    setup_logging()
    cfg = DbConfig.from_env()
    log.info("Pipeline start: %s@%s:%s/%s", cfg.user, cfg.host, cfg.port, cfg.dbname)
    pipeline_start = time.perf_counter()

    try:
        with step("1. Ensure database"):
            ensure_database(cfg, args.reset)

        conn = cfg.connect()
        try:
            with step("2. Create schemas, tables and procedures"):
                create_schemas_and_objects(conn)
            with step("3. Load bronze (CSV -> bronze via COPY FROM STDIN)"):
                load_bronze(conn)
            with step("4. Load silver (CALL silver.load_silver())"):
                load_silver(conn)
            with step("5. Create gold views"):
                create_gold(conn)
            with step("6. Quality checks"):
                ok = run_quality_checks(conn)
        finally:
            flush_notices(conn)
            conn.close()
    except psycopg2.Error as exc:
        log.error("Database error: %s", str(exc).strip())
        return 1

    log.info("=" * 70)
    elapsed = time.perf_counter() - pipeline_start
    if not ok:
        log.error("Pipeline finished with FAILED quality checks in %.2fs", elapsed)
        return 1
    log.info("Pipeline finished successfully in %.2fs", elapsed)
    return 0


if __name__ == "__main__":
    sys.exit(main())

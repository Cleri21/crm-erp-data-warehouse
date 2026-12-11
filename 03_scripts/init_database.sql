/*
=============================================================
Create Database and Schemas (PostgreSQL)
=============================================================
Script Purpose:
    Drops and recreates the 'datawarehouse' database, then creates the
    three medallion schemas: bronze, silver and gold.

How to run (psql, connected to the default 'postgres' database):
    psql -U postgres -d postgres -f 03_scripts/init_database.sql

    The Python pipeline (etl/run_pipeline.py) does the same thing
    without psql: it creates the database if it is missing, and
    `--reset` drops and recreates it.

WARNING:
    Running this script drops the entire 'datawarehouse' database if it exists.
    All data in it is permanently deleted.
*/

-- PostgreSQL cannot drop the database you are connected to, so run this from 'postgres'.
-- WITH (FORCE) (PostgreSQL 13+) disconnects other sessions, like SINGLE_USER WITH ROLLBACK IMMEDIATE.
DROP DATABASE IF EXISTS datawarehouse WITH (FORCE);

CREATE DATABASE datawarehouse;

-- psql meta-command: switch the session to the new database
\connect datawarehouse

CREATE SCHEMA IF NOT EXISTS bronze;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;

\set ON_ERROR_STOP on

-- Ce script est exécuté par initialiser_projet.sh dans la base tp23.
-- Les variables sont fournies par psql :
--   METABASE_DB_USER et METABASE_DB_PASSWORD.

-- Création idempotente du rôle de lecture seule.
SELECT format(
    'CREATE ROLE %I LOGIN PASSWORD %L',
    :'METABASE_DB_USER',
    :'METABASE_DB_PASSWORD'
)
WHERE NOT EXISTS (
    SELECT 1
    FROM pg_roles
    WHERE rolname = :'METABASE_DB_USER'
)\gexec

-- Le mot de passe est synchronisé si le projet est réinitialisé ou modifié.
SELECT format(
    'ALTER ROLE %I LOGIN PASSWORD %L',
    :'METABASE_DB_USER',
    :'METABASE_DB_PASSWORD'
)\gexec

SELECT format(
    'GRANT CONNECT ON DATABASE %I TO %I',
    current_database(),
    :'METABASE_DB_USER'
)\gexec

SELECT format(
    'GRANT USAGE ON SCHEMA public TO %I',
    :'METABASE_DB_USER'
)\gexec

SELECT format(
    'GRANT SELECT ON ALL TABLES IN SCHEMA public TO %I',
    :'METABASE_DB_USER'
)\gexec

SELECT format(
    'GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO %I',
    :'METABASE_DB_USER'
)\gexec

-- Les futures tables, vues et vues matérialisées restent lisibles par Metabase.
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT ON TABLES TO :"METABASE_DB_USER";

ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT ON SEQUENCES TO :"METABASE_DB_USER";

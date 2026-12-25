-- 00 · Comptes, droits et répertoire des CSV.  À exécuter avec SYS AS SYSDBA (SYSTEM ne peut pas donner DBMS_RLS).
-- Rejouable : supprime et recrée uniquement les comptes COVOIT*.
-- Mots de passe de TP, pour un usage local uniquement.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

BEGIN
  -- politiques d'audit d'une exécution précédente
  FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_policies WHERE policy_name = 'AUD_LECTURE_PASSAGER') LOOP
    -- une politique activée BY <compte> se désactive compte par compte
    FOR e IN (SELECT entity_name FROM audit_unified_enabled_policies
              WHERE policy_name = p.policy_name AND enabled_option = 'BY USER') LOOP
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name || ' BY "' || e.entity_name || '"';
    END LOOP;
    BEGIN EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name; EXCEPTION WHEN OTHERS THEN NULL; END;
    EXECUTE IMMEDIATE 'DROP AUDIT POLICY ' || p.policy_name;
  END LOOP;
  -- sessions encore ouvertes sur nos comptes
  FOR s IN (SELECT sid, serial# FROM v$session WHERE username LIKE 'COVOIT%') LOOP
    BEGIN EXECUTE IMMEDIATE 'ALTER SYSTEM KILL SESSION ''' || s.sid || ',' || s.serial# || ''' IMMEDIATE';
    EXCEPTION WHEN OTHERS THEN NULL; END;
  END LOOP;
  FOR u IN (SELECT username FROM dba_users WHERE username LIKE 'COVOIT%') LOOP
    EXECUTE IMMEDIATE 'DROP USER ' || u.username || ' CASCADE';
  END LOOP;
  FOR r IN (SELECT role FROM dba_roles WHERE role IN ('COVOIT_ROLE_AGENT', 'COVOIT_ROLE_ANALYSTE')) LOOP
    EXECUTE IMMEDIATE 'DROP ROLE ' || r.role;
  END LOOP;
END;
/

-- Schéma central (siège)
CREATE USER covoit IDENTIFIED BY "covoit" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE SEQUENCE, CREATE PROCEDURE, CREATE TRIGGER,
      CREATE TYPE, CREATE SYNONYM, CREATE MATERIALIZED VIEW, CREATE DATABASE LINK TO covoit;
-- plans d'exécution réels
GRANT SELECT_CATALOG_ROLE TO covoit;
-- sécurité par ligne (L5)
GRANT EXECUTE ON sys.dbms_rls TO covoit;
-- réécriture des requêtes par la vue matérialisée (L5)
GRANT QUERY REWRITE TO covoit;
-- politique d'audit unifié et lecture de la trace (L5)
GRANT AUDIT_ADMIN TO covoit;

-- Un schéma par site (L6)
CREATE USER covoit_rennes   IDENTIFIED BY "covoit" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
CREATE USER covoit_bordeaux IDENTIFIED BY "covoit" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
CREATE USER covoit_grenoble IDENTIFIED BY "covoit" DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW TO covoit_rennes, covoit_bordeaux, covoit_grenoble;

-- Rôles et comptes applicatifs (L5)
CREATE ROLE covoit_role_agent;
CREATE ROLE covoit_role_analyste;
CREATE USER covoit_agent_rennes   IDENTIFIED BY "covoit";
CREATE USER covoit_agent_grenoble IDENTIFIED BY "covoit";
CREATE USER covoit_analyste       IDENTIFIED BY "covoit";
GRANT CREATE SESSION TO covoit_agent_rennes, covoit_agent_grenoble, covoit_analyste;
GRANT covoit_role_agent    TO covoit_agent_rennes, covoit_agent_grenoble;
GRANT covoit_role_analyste TO covoit_analyste;

-- Répertoire des CSV dans le conteneur (rempli par executer.py)
CREATE OR REPLACE DIRECTORY covoit_donnees AS '/opt/covoit/donnees';
GRANT READ ON DIRECTORY covoit_donnees TO covoit;

SELECT username, account_status FROM dba_users WHERE username LIKE 'COVOIT%' ORDER BY username;
EXIT

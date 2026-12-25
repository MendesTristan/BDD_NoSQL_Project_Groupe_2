-- 09 · L5 : rôles, vues de restriction, sécurité par ligne (VPD) et audit unifié, avec la preuve de ce que voit chaque compte.
-- Compte COVOIT ; le script se reconnecte ensuite sous chaque compte applicatif créé par 00_comptes.sql.
-- Rejouable : supprime d'abord la politique de sécurité, la politique d'audit et les vues.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
COLUMN site FORMAT A10
COLUMN dbusername FORMAT A22
COLUMN action_name FORMAT A8
COLUMN object_name FORMAT A20
COLUMN libelle FORMAT A26
COLUMN compte FORMAT A22
COLUMN predicat FORMAT A20
COLUMN mois FORMAT A7
COLUMN categorie FORMAT A16
COLUMN grantee FORMAT A22
COLUMN table_name FORMAT A22
COLUMN privilege FORMAT A10
COLUMN granted_role FORMAT A22
COLUMN policy_name FORMAT A22
COLUMN function FORMAT A12
COLUMN entity_name FORMAT A22
COLUMN enabled_option FORMAT A10
COLUMN debut_utc NEW_VALUE v_debut_utc NOPRINT

BEGIN
  BEGIN DBMS_RLS.DROP_POLICY('COVOIT', 'V_RESERVATION_AGENT', 'POL_SITE_AGENT'); EXCEPTION WHEN OTHERS THEN NULL; END;
  FOR p IN (SELECT DISTINCT policy_name FROM audit_unified_policies WHERE policy_name = 'AUD_LECTURE_PASSAGER') LOOP
    -- une politique activée BY <compte> se désactive compte par compte
    FOR e IN (SELECT entity_name FROM audit_unified_enabled_policies
              WHERE policy_name = p.policy_name AND enabled_option = 'BY USER') LOOP
      EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name || ' BY "' || e.entity_name || '"';
    END LOOP;
    BEGIN EXECUTE IMMEDIATE 'NOAUDIT POLICY ' || p.policy_name; EXCEPTION WHEN OTHERS THEN NULL; END;
    EXECUTE IMMEDIATE 'DROP AUDIT POLICY aud_lecture_passager';
  END LOOP;
  FOR v IN (SELECT view_name FROM user_views WHERE view_name IN ('V_RESERVATION_AGENT', 'V_ACTIVITE_SITE')) LOOP
    EXECUTE IMMEDIATE 'DROP VIEW ' || v.view_name;
  END LOOP;
END;
/

PROMPT ################ 1. Vues de restriction (minimisation des données personnelles)
PROMPT == Agent de site : les réservations avec le nom du passager, sans courriel, téléphone ni date d'inscription
CREATE VIEW v_reservation_agent AS
SELECT r.id_reservation, r.date_reservation, r.statut, r.nb_places, r.montant, r.id_groupe,
       t.id_trajet, t.libelle, t.debut, t.id_agence, a.ville AS site,
       p.id_passager, p.nom, p.prenom
FROM reservation r
JOIN trajet t   ON t.id_trajet = r.id_trajet
JOIN agence a   ON a.id_agence = t.id_agence
JOIN passager p ON p.id_passager = r.id_passager;

PROMPT == Analyste du siège : activité agrégée par site, mois, catégorie et statut ; aucune donnée personnelle
CREATE VIEW v_activite_site AS
SELECT a.ville AS site, TO_CHAR(TRUNC(t.debut, 'MM'), 'YYYY-MM') AS mois, t.code_categorie AS categorie, r.statut,
       COUNT(*) AS reservations, SUM(r.nb_places) AS places, SUM(r.montant) AS montant
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
GROUP BY a.ville, TRUNC(t.debut, 'MM'), t.code_categorie, r.statut;

PROMPT ################ 2. Rôles : chaque rôle ne reçoit qu'une vue, jamais une table
GRANT SELECT ON v_reservation_agent TO covoit_role_agent;
GRANT SELECT ON v_activite_site     TO covoit_role_analyste;
SELECT grantee, table_name, privilege FROM user_tab_privs_made
WHERE grantee IN ('COVOIT_ROLE_AGENT', 'COVOIT_ROLE_ANALYSTE') ORDER BY grantee;
SELECT grantee AS compte, granted_role FROM dba_role_privs
WHERE granted_role IN ('COVOIT_ROLE_AGENT', 'COVOIT_ROLE_ANALYSTE') AND grantee LIKE 'COVOIT%' ORDER BY grantee;

PROMPT ################ 3. Sécurité par ligne (VPD) : un agent ne voit que les réservations des trajets de son site
-- Le site d'une réservation est celui de son trajet (RG15). Le site de l'agent se lit dans le nom du compte :
-- COVOIT_AGENT_RENNES -> agence dont la ville est Rennes. Tout autre compte que le propriétaire ne voit rien.
CREATE OR REPLACE FUNCTION fn_rls_site(p_schema VARCHAR2, p_objet VARCHAR2) RETURN VARCHAR2 IS
  v_compte VARCHAR2(128) := SYS_CONTEXT('USERENV', 'SESSION_USER');
  v_agence agence.id_agence%TYPE;
BEGIN
  IF v_compte = 'COVOIT' THEN
    RETURN NULL;
  ELSIF v_compte LIKE 'COVOIT\_AGENT\_%' ESCAPE '\' THEN
    SELECT id_agence INTO v_agence FROM agence
    WHERE role = 'site' AND UPPER(ville) = SUBSTR(v_compte, LENGTH('COVOIT_AGENT_') + 1);
    RETURN 'id_agence = ' || v_agence;
  END IF;
  RETURN '1 = 0';
EXCEPTION
  WHEN NO_DATA_FOUND THEN RETURN '1 = 0';
END;
/
BEGIN
  DBMS_RLS.ADD_POLICY(object_schema => 'COVOIT', object_name => 'V_RESERVATION_AGENT',
                      policy_name => 'POL_SITE_AGENT', function_schema => 'COVOIT',
                      policy_function => 'FN_RLS_SITE', statement_types => 'SELECT',
                      policy_type => DBMS_RLS.CONTEXT_SENSITIVE);
END;
/
SELECT object_name, policy_name, function, sel, enable FROM user_policies;

PROMPT ################ 4. Audit unifié : toute lecture de données personnelles par un compte applicatif est tracée
CREATE AUDIT POLICY aud_lecture_passager
  ACTIONS SELECT ON covoit.passager, SELECT ON covoit.v_reservation_agent;
AUDIT POLICY aud_lecture_passager BY covoit_agent_rennes, covoit_agent_grenoble, covoit_analyste;
SELECT policy_name, enabled_option, entity_name, success, failure FROM audit_unified_enabled_policies
WHERE policy_name = 'AUD_LECTURE_PASSAGER' ORDER BY entity_name;

-- Début de la démonstration, pour ne lire ensuite que les traces de cette exécution
SELECT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD HH24:MI:SS.FF6') AS debut_utc FROM dual;

PROMPT ################ 5. Preuves : ce que voit (et ne voit pas) chaque compte
PROMPT
PROMPT ======== COVOIT (propriétaire, siège) : toutes les réservations des trois sites
SELECT site, COUNT(*) AS reservations FROM v_reservation_agent GROUP BY site ORDER BY site;
SELECT COUNT(*) AS resa_passager_4822, COUNT(DISTINCT site) AS sites FROM v_reservation_agent WHERE id_passager = 4822;

WHENEVER SQLERROR CONTINUE
PROMPT
PROMPT ======== COVOIT_AGENT_RENNES
CONNECT covoit_agent_rennes/covoit@//localhost:1521/FREEPDB1
SELECT SYS_CONTEXT('USERENV', 'SESSION_USER') AS compte FROM dual;
PROMPT -- voit : les seules réservations de Rennes
SELECT site, COUNT(*) AS reservations FROM covoit.v_reservation_agent GROUP BY site ORDER BY site;
PROMPT -- le passager 4822 a réservé sur trois sites ; l'agent de Rennes ne voit que ses trajets de Rennes
SELECT id_reservation, site, libelle, nom, prenom, statut FROM covoit.v_reservation_agent
WHERE id_passager = 4822 ORDER BY id_reservation;
PROMPT -- ne voit pas : le courriel (absent de la vue) -> ORA-00904 attendu
SELECT email FROM covoit.v_reservation_agent WHERE ROWNUM = 1;
PROMPT -- ne voit pas : la table PASSAGER -> ORA-00942 attendu
SELECT COUNT(*) FROM covoit.passager;
PROMPT -- ne voit pas : la vue de l'analyste -> ORA-00942 attendu
SELECT COUNT(*) FROM covoit.v_activite_site;

PROMPT
PROMPT ======== COVOIT_AGENT_GRENOBLE
CONNECT covoit_agent_grenoble/covoit@//localhost:1521/FREEPDB1
PROMPT -- voit : les seules réservations de Grenoble
SELECT site, COUNT(*) AS reservations FROM covoit.v_reservation_agent GROUP BY site ORDER BY site;
SELECT COUNT(*) AS resa_passager_4822 FROM covoit.v_reservation_agent WHERE id_passager = 4822;
PROMPT -- ne voit pas : une réservation d'un autre site, même désignée par son identifiant (réservation de Rennes ci-dessus)
SELECT COUNT(*) AS lignes_vues FROM covoit.v_reservation_agent
WHERE id_reservation = (SELECT MIN(id_reservation) FROM covoit.v_reservation_agent WHERE site = 'Rennes');
PROMPT -- ne peut pas modifier : SELECT seulement -> ORA-41900 attendu
UPDATE covoit.v_reservation_agent SET statut = 'ANNULEE' WHERE ROWNUM = 1;

PROMPT
PROMPT ======== COVOIT_ANALYSTE
CONNECT covoit_analyste/covoit@//localhost:1521/FREEPDB1
PROMPT -- voit : l'activité agrégée (été 2026, catégorie vacances, réservations confirmées)
SELECT site, mois, categorie, reservations, places, montant FROM covoit.v_activite_site
WHERE mois IN ('2026-07', '2026-08') AND categorie = 'vacances' AND statut = 'CONFIRMEE' ORDER BY site, mois;
PROMPT -- ne voit pas : les réservations nominatives -> ORA-00942 attendu
SELECT COUNT(*) FROM covoit.v_reservation_agent;
PROMPT -- ne voit pas : la table PASSAGER -> ORA-00942 attendu
SELECT COUNT(*) FROM covoit.passager;

PROMPT
PROMPT ======== Retour sous COVOIT : la trace d'audit de cette démonstration
CONNECT covoit/covoit@//localhost:1521/FREEPDB1
WHENEVER SQLERROR EXIT FAILURE
@@_format.sql
COLUMN dbusername FORMAT A22
COLUMN action_name FORMAT A8
COLUMN object_name FORMAT A20
-- Oracle 23ai écrit la trace immédiatement (plus de file d'attente à vider par DBMS_AUDIT_MGMT).
SELECT dbusername, action_name, object_name, return_code, COUNT(*) AS lectures
FROM unified_audit_trail
WHERE unified_audit_policies LIKE '%AUD_LECTURE_PASSAGER%'
  AND event_timestamp_utc >= TO_TIMESTAMP('&v_debut_utc', 'YYYY-MM-DD HH24:MI:SS.FF6')
GROUP BY dbusername, action_name, object_name, return_code
ORDER BY dbusername, object_name, return_code;
EXIT

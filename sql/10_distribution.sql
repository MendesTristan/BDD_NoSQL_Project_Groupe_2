-- 10 · L6 : fragmentation par site, un schéma par site, liens de base de données et vues globales au siège.  Compte COVOIT.
-- Les trois sites sont simulés par trois schémas de la même base (COVOIT_RENNES, COVOIT_BORDEAUX, COVOIT_GRENOBLE) ;
-- le siège (COVOIT) ne les atteint que par des liens de base de données, comme s'ils étaient sur trois serveurs.
-- Rejouable : chaque fragment est reconstruit, les liens et les vues sont recréés.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
COLUMN schema_site FORMAT A16
COLUMN db_link FORMAT A14
COLUMN username FORMAT A16
COLUMN host FORMAT A28
COLUMN fragment FORMAT A10
COLUMN table_globale FORMAT A12
COLUMN plan_table_output FORMAT A160
SET LINESIZE 200

PROMPT ################ 1. Répartition mesurée, qui fonde le choix de fragmenter par site
SELECT a.ville AS site,
       (SELECT COUNT(*) FROM passager p WHERE p.id_agence = a.id_agence) AS passagers,
       (SELECT COUNT(*) FROM trajet t WHERE t.id_agence = a.id_agence) AS trajets,
       (SELECT COUNT(*) FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
        WHERE t.id_agence = a.id_agence) AS reservations,
       (SELECT COUNT(*) FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
        JOIN passager p ON p.id_passager = r.id_passager
        WHERE t.id_agence = a.id_agence AND p.id_agence <> a.id_agence) AS resa_passager_autre_site
FROM agence a WHERE a.role = 'site' ORDER BY a.ville;
PROMPT == Opérations groupées : combien engagent plusieurs sites (elles devront être distribuées)
SELECT COUNT(*) AS groupes, SUM(CASE WHEN nb_sites > 1 THEN 1 ELSE 0 END) AS groupes_multisites
FROM (SELECT r.id_groupe, COUNT(DISTINCT t.id_agence) AS nb_sites
      FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
      WHERE r.id_groupe IS NOT NULL GROUP BY r.id_groupe);

PROMPT ################ 2. Chargement initial des fragments depuis le siège
-- Droits de lecture temporaires, retirés juste après la copie : en régime normal, un site ne lit rien du siège.
GRANT SELECT ON agence      TO covoit_rennes, covoit_bordeaux, covoit_grenoble;
GRANT SELECT ON categorie   TO covoit_rennes, covoit_bordeaux, covoit_grenoble;
GRANT SELECT ON passager    TO covoit_rennes, covoit_bordeaux, covoit_grenoble;
GRANT SELECT ON trajet      TO covoit_rennes, covoit_bordeaux, covoit_grenoble;
GRANT SELECT ON reservation TO covoit_rennes, covoit_bordeaux, covoit_grenoble;

@@_fragment.sql covoit_rennes 2
@@_fragment.sql covoit_bordeaux 3
@@_fragment.sql covoit_grenoble 4

CONNECT covoit/covoit@//localhost:1521/FREEPDB1
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
COLUMN db_link FORMAT A14
COLUMN username FORMAT A16
COLUMN host FORMAT A28
COLUMN fragment FORMAT A10
COLUMN table_globale FORMAT A12
COLUMN plan_table_output FORMAT A160
SET LINESIZE 200
REVOKE SELECT ON agence      FROM covoit_rennes, covoit_bordeaux, covoit_grenoble;
REVOKE SELECT ON categorie   FROM covoit_rennes, covoit_bordeaux, covoit_grenoble;
REVOKE SELECT ON passager    FROM covoit_rennes, covoit_bordeaux, covoit_grenoble;
REVOKE SELECT ON trajet      FROM covoit_rennes, covoit_bordeaux, covoit_grenoble;
REVOKE SELECT ON reservation FROM covoit_rennes, covoit_bordeaux, covoit_grenoble;

PROMPT ################ 3. Liens de base de données du siège vers chaque site
BEGIN
  FOR v IN (SELECT view_name FROM user_views WHERE view_name LIKE 'V\_%\_GLOBAL' ESCAPE '\') LOOP
    EXECUTE IMMEDIATE 'DROP VIEW ' || v.view_name;
  END LOOP;
  FOR l IN (SELECT db_link FROM user_db_links) LOOP
    EXECUTE IMMEDIATE 'DROP DATABASE LINK ' || l.db_link;
  END LOOP;
END;
/
-- En production, USING désignerait le serveur de chaque site ; ici, la même base, atteinte par le réseau.
CREATE DATABASE LINK lien_rennes   CONNECT TO covoit_rennes   IDENTIFIED BY "covoit" USING '//localhost:1521/FREEPDB1';
CREATE DATABASE LINK lien_bordeaux CONNECT TO covoit_bordeaux IDENTIFIED BY "covoit" USING '//localhost:1521/FREEPDB1';
CREATE DATABASE LINK lien_grenoble CONNECT TO covoit_grenoble IDENTIFIED BY "covoit" USING '//localhost:1521/FREEPDB1';
SELECT db_link, username, host FROM user_db_links ORDER BY db_link;

PROMPT ################ 4. Vues globales au siège : la réunion des fragments (reconstruction)
CREATE VIEW v_passager_global AS
SELECT 'Rennes' AS fragment, p.* FROM passager@lien_rennes p
UNION ALL SELECT 'Bordeaux', p.* FROM passager@lien_bordeaux p
UNION ALL SELECT 'Grenoble', p.* FROM passager@lien_grenoble p;

CREATE VIEW v_trajet_global AS
SELECT 'Rennes' AS fragment, t.* FROM trajet@lien_rennes t
UNION ALL SELECT 'Bordeaux', t.* FROM trajet@lien_bordeaux t
UNION ALL SELECT 'Grenoble', t.* FROM trajet@lien_grenoble t;

CREATE VIEW v_reservation_global AS
SELECT 'Rennes' AS fragment, r.* FROM reservation@lien_rennes r
UNION ALL SELECT 'Bordeaux', r.* FROM reservation@lien_bordeaux r
UNION ALL SELECT 'Grenoble', r.* FROM reservation@lien_grenoble r;

PROMPT ################ 5. Correction de la fragmentation : complétude, disjonction, reconstruction
PROMPT == Complétude : chaque fragment, et leur somme, comparés à la table centrale
SELECT fragment, COUNT(*) AS lignes FROM v_reservation_global GROUP BY ROLLUP (fragment) ORDER BY fragment;
SELECT 'PASSAGER' AS table_globale, (SELECT COUNT(*) FROM passager) AS centrale, (SELECT COUNT(*) FROM v_passager_global) AS fragments FROM dual
UNION ALL SELECT 'TRAJET', (SELECT COUNT(*) FROM trajet), (SELECT COUNT(*) FROM v_trajet_global) FROM dual
UNION ALL SELECT 'RESERVATION', (SELECT COUNT(*) FROM reservation), (SELECT COUNT(*) FROM v_reservation_global) FROM dual;

PROMPT == Disjonction : aucune clé n'apparaît dans deux fragments
SELECT 'PASSAGER' AS table_globale, COUNT(*) AS cles_en_double
FROM (SELECT id_passager FROM v_passager_global GROUP BY id_passager HAVING COUNT(*) > 1)
UNION ALL SELECT 'TRAJET', COUNT(*) FROM (SELECT id_trajet FROM v_trajet_global GROUP BY id_trajet HAVING COUNT(*) > 1)
UNION ALL SELECT 'RESERVATION', COUNT(*) FROM (SELECT id_reservation FROM v_reservation_global GROUP BY id_reservation HAVING COUNT(*) > 1);

PROMPT == Reconstruction : la réunion des fragments redonne exactement la table centrale (différences dans les deux sens)
SELECT 'RESERVATION' AS table_globale,
  (SELECT COUNT(*) FROM (SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe FROM reservation
                         MINUS SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe FROM v_reservation_global)) AS manquantes,
  (SELECT COUNT(*) FROM (SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe FROM v_reservation_global
                         MINUS SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe FROM reservation)) AS en_trop
FROM dual
UNION ALL
SELECT 'TRAJET',
  (SELECT COUNT(*) FROM (SELECT id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire FROM trajet
                         MINUS SELECT id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire FROM v_trajet_global)),
  (SELECT COUNT(*) FROM (SELECT id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire FROM v_trajet_global
                         MINUS SELECT id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire FROM trajet))
FROM dual
UNION ALL
SELECT 'PASSAGER',
  (SELECT COUNT(*) FROM (SELECT id_passager, nom, prenom, email, telephone, id_agence, date_inscription FROM passager
                         MINUS SELECT id_passager, nom, prenom, email, telephone, id_agence, date_inscription FROM v_passager_global)),
  (SELECT COUNT(*) FROM (SELECT id_passager, nom, prenom, email, telephone, id_agence, date_inscription FROM v_passager_global
                         MINUS SELECT id_passager, nom, prenom, email, telephone, id_agence, date_inscription FROM passager))
FROM dual;

PROMPT ################ 6. Requêtes distribuées
PROMPT == C5 (chiffre d'affaires par site) recalculé sur la vue globale
SELECT fragment AS site, SUM(montant) AS ca FROM v_reservation_global WHERE statut = 'CONFIRMEE'
GROUP BY fragment ORDER BY fragment;
PROMPT == Le même résultat sur la base centrale
SELECT a.ville AS site, SUM(r.montant) AS ca
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.statut = 'CONFIRMEE' GROUP BY a.ville ORDER BY a.ville;

PROMPT == Plan de C5 sur la vue globale : le filtre est exécuté sur chaque site, mais la somme au siège
PROMPT == (chaque site envoie toutes ses réservations confirmées par le lien)
EXPLAIN PLAN FOR
SELECT fragment, SUM(montant) FROM v_reservation_global WHERE statut = 'CONFIRMEE' GROUP BY fragment;
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +REMOTE +PREDICATE'));
PROMPT == C5 réécrit : chaque site agrège chez lui et n'envoie qu'une ligne (SUM dans le Remote SQL)
EXPLAIN PLAN FOR
SELECT 'Rennes' AS site, ca FROM (SELECT SUM(montant) AS ca FROM reservation@lien_rennes WHERE statut = 'CONFIRMEE')
UNION ALL SELECT 'Bordeaux', ca FROM (SELECT SUM(montant) AS ca FROM reservation@lien_bordeaux WHERE statut = 'CONFIRMEE')
UNION ALL SELECT 'Grenoble', ca FROM (SELECT SUM(montant) AS ca FROM reservation@lien_grenoble WHERE statut = 'CONFIRMEE');
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, NULL, 'BASIC +REMOTE'));
PROMPT == Volume reçu par le siège : vue globale contre agrégation sur chaque site (statistique « bytes received via SQL*Net from dblink »)
DECLARE
  v_ca NUMBER;
  FUNCTION recus RETURN NUMBER IS v NUMBER;
  BEGIN
    EXECUTE IMMEDIATE 'SELECT m.value FROM v$mystat m JOIN v$statname n ON n.statistic# = m.statistic#'
      || ' WHERE n.name = ''bytes received via SQL*Net from dblink''' INTO v;
    RETURN v;
  END;
  PROCEDURE mesurer(p_libelle VARCHAR2, p_sql VARCHAR2) IS v_avant NUMBER;
  BEGIN
    EXECUTE IMMEDIATE p_sql INTO v_ca;
    v_avant := recus;
    EXECUTE IMMEDIATE p_sql INTO v_ca;
    DBMS_OUTPUT.PUT_LINE(RPAD(p_libelle, 44) || LPAD(TO_CHAR(recus - v_avant, '999G999G990'), 14) || ' octets reçus');
  END;
BEGIN
  mesurer('somme sur la vue globale',
          'SELECT SUM(montant) FROM v_reservation_global WHERE statut = ''CONFIRMEE''');
  mesurer('somme calculée sur chaque site',
          'SELECT SUM(ca) FROM (SELECT SUM(montant) ca FROM reservation@lien_rennes WHERE statut = ''CONFIRMEE'''
          || ' UNION ALL SELECT SUM(montant) FROM reservation@lien_bordeaux WHERE statut = ''CONFIRMEE'''
          || ' UNION ALL SELECT SUM(montant) FROM reservation@lien_grenoble WHERE statut = ''CONFIRMEE'')');
END;
/

PROMPT == Requête locale d'un site : l'agent de Rennes ne touche qu'un lien
SELECT COUNT(*) AS reservations_rennes, SUM(CASE statut WHEN 'CONFIRMEE' THEN montant END) AS ca_rennes
FROM reservation@lien_rennes;

PROMPT == Requête qui traverse les sites : l'historique du passager 4822 (rattaché à un seul site, réservations sur trois)
SELECT r.fragment AS site_trajet, p.fragment AS site_passager, COUNT(*) AS reservations
FROM v_reservation_global r JOIN v_passager_global p ON p.id_passager = r.id_passager
WHERE r.id_passager = 4822 GROUP BY r.fragment, p.fragment ORDER BY r.fragment;

PROMPT ################ 7. Le prédicat de fragmentation est garanti par chaque site
WHENEVER SQLERROR CONTINUE
PROMPT == Un trajet de Grenoble inséré dans le fragment de Rennes -> ORA-02290 (CK_FRAG_TRAJET) attendu
INSERT INTO trajet@lien_rennes (id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire, places_confirmees)
VALUES (-1, 'Test fragment', 'vacances', 4, DATE '2026-08-01', 60, 3, 20, 0);
ROLLBACK;
WHENEVER SQLERROR EXIT FAILURE
EXIT

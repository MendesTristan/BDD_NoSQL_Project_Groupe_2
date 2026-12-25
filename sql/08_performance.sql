-- 08 · L5 : trois requêtes lentes, plan et blocs lus avant et après optimisation ; vue matérialisée.  Compte COVOIT.
-- Rejouable : supprime d'abord les index et la vue matérialisée créés ici, pour mesurer l'état « avant ».
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
SET LINESIZE 220
COLUMN plan_table_output FORMAT A220
COLUMN requete FORMAT A4
COLUMN libelle FORMAT A70
COLUMN libelle_court FORMAT A20
COLUMN phase FORMAT A6
COLUMN index_name FORMAT A22
COLUMN table_name FORMAT A14
COLUMN mview_name FORMAT A18

BEGIN
  FOR i IN (SELECT index_name FROM user_indexes WHERE index_name IN ('IX_RESA_PASSAGER', 'IX_TRAJET_RECHERCHE')) LOOP
    EXECUTE IMMEDIATE 'DROP INDEX ' || i.index_name;
  END LOOP;
  FOR m IN (SELECT mview_name FROM user_mviews WHERE mview_name = 'MV_ACTIVITE_MOIS') LOOP
    EXECUTE IMMEDIATE 'DROP MATERIALIZED VIEW ' || m.mview_name;
  END LOOP;
  FOR t IN (SELECT table_name FROM user_tables WHERE table_name IN ('PERF_REQUETE', 'PERF_MESURE')) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' PURGE';
  END LOOP;
END;
/

-- Les trois requêtes, écrites une seule fois ; {PHASE} est remplacé par AVANT ou APRES pour retrouver chaque plan.
CREATE TABLE perf_requete (
  requete  VARCHAR2(4)     CONSTRAINT pk_perf_requete PRIMARY KEY,
  libelle  VARCHAR2(200)   CONSTRAINT nn_perf_libelle NOT NULL,
  texte    VARCHAR2(4000)  CONSTRAINT nn_perf_texte NOT NULL
);
CREATE TABLE perf_mesure (
  requete  VARCHAR2(4),
  phase    VARCHAR2(6),
  lignes   NUMBER,
  blocs    NUMBER,
  CONSTRAINT pk_perf_mesure PRIMARY KEY (requete, phase)
);

-- Q1 : page « Mes réservations » du passager qui en a le plus (4822, 34 réservations) ; lue à chaque connexion.
INSERT INTO perf_requete VALUES ('Q1', 'Historique des réservations d''un passager (page « Mes réservations »)', q'[
SELECT /*+ gather_plan_statistics */ /* L5_Q1_{PHASE} */ r.id_reservation, r.date_reservation, r.statut, r.montant,
       t.libelle, t.debut, a.ville
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.id_passager = 4822
ORDER BY t.debut DESC]');

-- Q2 : la recherche du pic « départs en vacances » : trajets vacances de Bordeaux le 13/08/2026 (jour le plus chargé) avec une place libre.
INSERT INTO perf_requete VALUES ('Q2', 'Recherche des trajets « vacances » de Bordeaux avec une place libre, le 13/08/2026', q'[
SELECT /*+ gather_plan_statistics */ /* L5_Q2_{PHASE} */ t.id_trajet, t.libelle, t.debut, t.prix_unitaire,
       t.capacite - t.places_confirmees AS places_libres
FROM trajet t
WHERE t.id_agence = 3 AND t.code_categorie = 'vacances'
  AND t.debut >= DATE '2026-08-13' AND t.debut < DATE '2026-08-14'
  AND t.capacite - t.places_confirmees >= 1
ORDER BY t.debut FETCH FIRST 20 ROWS ONLY]');

-- Q3 : tableau de bord du siège : chiffre d'affaires de l'été 2026 par site et par mois (réservations confirmées).
INSERT INTO perf_requete VALUES ('Q3', 'Tableau de bord : chiffre d''affaires et places vendues par site, juillet et août 2026', q'[
SELECT /*+ gather_plan_statistics */ /* L5_Q3_{PHASE} */ a.ville, TRUNC(t.debut, 'MM') AS mois,
       COUNT(*) AS reservations, SUM(r.nb_places) AS places, SUM(r.montant) AS ca
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.statut = 'CONFIRMEE' AND TRUNC(t.debut, 'MM') IN (DATE '2026-07-01', DATE '2026-08-01')
GROUP BY a.ville, TRUNC(t.debut, 'MM')
ORDER BY a.ville, mois]');
COMMIT;

-- Exécute une requête deux fois et ne mesure que la seconde (plan déjà calculé, blocs en cache) :
-- « session logical reads » = blocs lus, comme dans la mesure du compteur en L3.
-- AUTHID CURRENT_USER et SQL dynamique : V$MYSTAT est lisible par le rôle SELECT_CATALOG_ROLE,
-- et un rôle n'est actif dans une procédure qu'avec les droits de l'appelant.
CREATE OR REPLACE PROCEDURE perf_mesurer(p_requete VARCHAR2, p_phase VARCHAR2) AUTHID CURRENT_USER IS
  v_sql VARCHAR2(4000); v_avant NUMBER; v_blocs NUMBER; v_lignes NUMBER;
  FUNCTION lus RETURN NUMBER IS v NUMBER;
  BEGIN
    EXECUTE IMMEDIATE 'SELECT m.value FROM v$mystat m JOIN v$statname n ON n.statistic# = m.statistic#'
      || ' WHERE n.name = ''session logical reads''' INTO v;
    RETURN v;
  END;
  FUNCTION executer RETURN NUMBER IS c INTEGER; n NUMBER := 0; ignore INTEGER;
  BEGIN
    c := DBMS_SQL.OPEN_CURSOR;
    DBMS_SQL.PARSE(c, v_sql, DBMS_SQL.NATIVE);
    ignore := DBMS_SQL.EXECUTE(c);
    WHILE DBMS_SQL.FETCH_ROWS(c) > 0 LOOP n := n + 1; END LOOP;
    DBMS_SQL.CLOSE_CURSOR(c);
    RETURN n;
  END;
BEGIN
  SELECT LTRIM(REPLACE(texte, '{PHASE}', p_phase), CHR(10)) INTO v_sql FROM perf_requete WHERE requete = p_requete;
  v_lignes := executer;
  v_avant := lus;
  v_lignes := executer;
  v_blocs := lus - v_avant;
  MERGE INTO perf_mesure m USING (SELECT p_requete r, p_phase p FROM dual) s ON (m.requete = s.r AND m.phase = s.p)
  WHEN MATCHED THEN UPDATE SET lignes = v_lignes, blocs = v_blocs
  WHEN NOT MATCHED THEN INSERT VALUES (p_requete, p_phase, v_lignes, v_blocs);
  COMMIT;
END;
/

PROMPT
PROMPT ################ AVANT : aucun index secondaire, aucune vue matérialisée
SELECT index_name, table_name FROM user_indexes
WHERE table_name IN ('RESERVATION', 'TRAJET') ORDER BY table_name, index_name;

BEGIN
  perf_mesurer('Q1', 'AVANT');
  perf_mesurer('Q2', 'AVANT');
  perf_mesurer('Q3', 'AVANT');
END;
/
PROMPT == Q1 AVANT · historique d'un passager : RESERVATION est lue en entier faute d'index sur id_passager
@@_plan.sql L5_Q1_AVANT
PROMPT == Q2 AVANT · recherche de trajets : TRAJET (342 857 lignes) est lue en entier pour une vingtaine de trajets
@@_plan.sql L5_Q2_AVANT
PROMPT == Q3 AVANT · tableau de bord : les deux grandes tables sont lues et jointes à chaque affichage
@@_plan.sql L5_Q3_AVANT

PROMPT
PROMPT ################ OPTIMISATION
PROMPT == Q1 : index sur la clé étrangère RESERVATION.id_passager
-- Il sert aussi aux verrous : sans lui, supprimer un passager verrouille toute la table RESERVATION.
CREATE INDEX ix_resa_passager ON reservation (id_passager);

PROMPT == Q2 : index composé dans l'ordre des critères de recherche (égalités puis intervalle de dates)
CREATE INDEX ix_trajet_recherche ON trajet (id_agence, code_categorie, debut);

PROMPT == Q3 : vue matérialisée agrégée par site, mois et statut, utilisée par réécriture de requête
-- Rafraîchie à la demande (chaque nuit) et non à chaque validation : pendant le pic, une mise à jour ON COMMIT
-- ajouterait un travail et un verrou sur la vue à chaque réservation. Tant qu'elle n'est pas rafraîchie,
-- QUERY_REWRITE_INTEGRITY = ENFORCED empêche de l'utiliser : la requête retombe sur les tables, jamais sur un chiffre faux.
CREATE MATERIALIZED VIEW mv_activite_mois
  BUILD IMMEDIATE REFRESH COMPLETE ON DEMAND ENABLE QUERY REWRITE AS
SELECT a.ville, TRUNC(t.debut, 'MM') AS mois, r.statut,
       COUNT(*) AS reservations, SUM(r.nb_places) AS places, SUM(r.montant) AS ca
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
GROUP BY a.ville, TRUNC(t.debut, 'MM'), r.statut;

BEGIN DBMS_STATS.GATHER_TABLE_STATS(USER, 'MV_ACTIVITE_MOIS'); END;
/
SELECT mview_name, rewrite_enabled, refresh_mode, refresh_method, staleness FROM user_mviews;
SELECT COUNT(*) AS lignes_vue FROM mv_activite_mois;

PROMPT
PROMPT ################ APRÈS
BEGIN
  perf_mesurer('Q1', 'APRES');
  perf_mesurer('Q2', 'APRES');
  perf_mesurer('Q3', 'APRES');
END;
/
PROMPT == Q1 APRÈS · parcours de l'index IX_RESA_PASSAGER, puis accès aux seules lignes du passager
@@_plan.sql L5_Q1_APRES
PROMPT == Q2 APRÈS · parcours d'intervalle de IX_TRAJET_RECHERCHE sur un seul jour
@@_plan.sql L5_Q2_APRES
PROMPT == Q3 APRÈS · la requête, inchangée, est réécrite sur MV_ACTIVITE_MOIS (MAT_VIEW REWRITE ACCESS)
@@_plan.sql L5_Q3_APRES

PROMPT
PROMPT ################ BILAN · blocs lus (session logical reads, seconde exécution)
SELECT p.requete, SUBSTR(p.libelle, 1, 70) AS libelle, av.lignes,
       av.blocs AS blocs_avant, ap.blocs AS blocs_apres, ROUND(av.blocs / NULLIF(ap.blocs, 0), 1) AS gain_x
FROM perf_requete p JOIN perf_mesure av ON av.requete = p.requete AND av.phase = 'AVANT'
JOIN perf_mesure ap ON ap.requete = p.requete AND ap.phase = 'APRES'
ORDER BY p.requete;

PROMPT == Mêmes résultats avant et après (nombre de lignes renvoyées)
SELECT requete, COUNT(DISTINCT lignes) AS versions_resultat, MAX(lignes) AS lignes
FROM perf_mesure GROUP BY requete ORDER BY requete;

PROMPT
PROMPT ################ Résultat de Q3 (tableau de bord de l'été 2026)
SELECT a.ville, TO_CHAR(TRUNC(t.debut, 'MM'), 'YYYY-MM') AS mois,
       COUNT(*) AS reservations, SUM(r.nb_places) AS places, SUM(r.montant) AS ca
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.statut = 'CONFIRMEE' AND TRUNC(t.debut, 'MM') IN (DATE '2026-07-01', DATE '2026-08-01')
GROUP BY a.ville, TRUNC(t.debut, 'MM')
ORDER BY a.ville, mois;

PROMPT
PROMPT ################ Rafraîchissement nocturne (tâche planifiée en production), durée mesurée
SET TIMING ON
EXEC DBMS_MVIEW.REFRESH('MV_ACTIVITE_MOIS', 'C')
SET TIMING OFF
SELECT mview_name, staleness, TO_CHAR(last_refresh_end_time, 'YYYY-MM-DD HH24:MI') AS rafraichie FROM user_mviews;

DROP PROCEDURE perf_mesurer;
EXIT

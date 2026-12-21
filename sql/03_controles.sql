-- 03 · L2 : les neuf valeurs de contrôle.  Compte COVOIT.
-- La table RESERVATION ne contient que les opérations valides ; les autres sont dans RESERVATION_REJETEE.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

PROMPT == C1 · personnes distinctes (sur le fichier source, puis sur la table fusionnée)
SELECT COUNT(DISTINCT NVL(LOWER(REGEXP_REPLACE(email, '[[:space:]]')), 'id-' || id_passager)) AS c1_fichier
FROM ext_passagers;
SELECT COUNT(*) AS c1 FROM passager;

PROMPT == C2 · opérations non valides, par motif
SELECT NVL(motif, 'TOTAL') AS motif, COUNT(*) AS c2 FROM reservation_rejetee GROUP BY ROLLUP (motif);

PROMPT == C3 · opérations valides confirmées
SELECT COUNT(*) AS c3 FROM reservation WHERE statut = 'CONFIRMEE';

PROMPT == C4 · jour où le plus d'opérations valides ont été passées
SELECT TO_CHAR(TRUNC(date_reservation), 'YYYY-MM-DD') AS jour, COUNT(*) AS c4
FROM reservation GROUP BY TRUNC(date_reservation) ORDER BY c4 DESC FETCH FIRST 1 ROW WITH TIES;

PROMPT == C5 · chiffre d'affaires par site
SELECT a.id_agence, a.ville, SUM(r.montant) AS c5
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.statut = 'CONFIRMEE' GROUP BY a.id_agence, a.ville ORDER BY a.id_agence;

PROMPT == C6 · personnes ayant des opérations valides sur au moins deux sites
SELECT COUNT(*) AS c6 FROM (
  SELECT r.id_passager FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
  GROUP BY r.id_passager HAVING COUNT(DISTINCT t.id_agence) >= 2);

PROMPT == C7 · trajets en sur-réservation
SELECT COUNT(*) AS c7 FROM (
  SELECT t.id_trajet FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
  WHERE r.statut = 'CONFIRMEE' GROUP BY t.id_trajet, t.capacite HAVING SUM(r.nb_places) > t.capacite);

PROMPT == C8 · opérations groupées dont les opérations valides engagent au moins deux sites
SELECT COUNT(*) AS c8 FROM (
  SELECT r.id_groupe FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
  WHERE r.id_groupe IS NOT NULL GROUP BY r.id_groupe HAVING COUNT(DISTINCT t.id_agence) >= 2);

PROMPT == C9 · places confirmées par catégorie
SELECT t.code_categorie, SUM(r.nb_places) AS c9
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet
WHERE r.statut = 'CONFIRMEE' GROUP BY t.code_categorie ORDER BY t.code_categorie;
EXIT

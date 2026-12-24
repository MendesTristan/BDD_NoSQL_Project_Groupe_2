-- 04 · L2 : dix requêtes métier.  Compte COVOIT.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

PROMPT == R01 (jointure externe) · Par site, combien de trajets proposés n'ont jamais été réservés ?
SELECT a.ville, COUNT(DISTINCT t.id_trajet) AS trajets,
       COUNT(DISTINCT CASE WHEN r.id_reservation IS NULL THEN t.id_trajet END) AS jamais_reserves,
       ROUND(100 * COUNT(DISTINCT CASE WHEN r.id_reservation IS NULL THEN t.id_trajet END)
                 / NULLIF(COUNT(DISTINCT t.id_trajet), 0), 1) AS pct
FROM agence a
LEFT JOIN trajet t      ON t.id_agence = a.id_agence
LEFT JOIN reservation r ON r.id_trajet = t.id_trajet
WHERE a.role = 'site'
GROUP BY a.ville ORDER BY a.ville;

PROMPT == R02 (HAVING) · Quels passagers ont confirmé au moins 25 réservations ?
SELECT p.id_passager, p.nom, p.prenom, COUNT(*) AS nb_resa, SUM(r.montant) AS depense
FROM passager p JOIN reservation r ON r.id_passager = p.id_passager
WHERE r.statut = 'CONFIRMEE'
GROUP BY p.id_passager, p.nom, p.prenom
HAVING COUNT(*) >= 25 ORDER BY nb_resa DESC, p.id_passager;

PROMPT == R03 (sous-requête corrélée) · Par site, combien de trajets de juillet 2026 coûtent plus de 1,7 fois le prix moyen de leur site ?
SELECT a.ville, COUNT(*) AS trajets_chers, MIN(t.prix_unitaire) AS prix_min
FROM trajet t JOIN agence a ON a.id_agence = t.id_agence
WHERE t.debut >= DATE '2026-07-01' AND t.debut < DATE '2026-08-01'
  AND t.prix_unitaire > 1.7 * (SELECT AVG(t2.prix_unitaire) FROM trajet t2 WHERE t2.id_agence = t.id_agence)
GROUP BY a.ville ORDER BY a.ville;

PROMPT == R04 (division) · Combien de passagers ont confirmé au moins un trajet sur chacun des trois sites et quel pourcentage des passagers représentent-ils ?
WITH requis AS (SELECT id_agence FROM agence WHERE role = 'site'),
     fait   AS (SELECT DISTINCT r.id_passager, t.id_agence
                FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet WHERE r.statut = 'CONFIRMEE'),
     -- (passagers x sites) - fait = sites manquants ; le quotient est ce qui n'a aucun manque
     manque AS (SELECT p.id_passager, q.id_agence FROM passager p CROSS JOIN requis q
                MINUS SELECT id_passager, id_agence FROM fait)
SELECT q.n AS passagers_trois_sites, ROUND(100 * q.n / t.n, 1) AS pct
FROM (SELECT COUNT(*) AS n FROM passager WHERE id_passager NOT IN (SELECT id_passager FROM manque)) q,
     (SELECT COUNT(*) AS n FROM passager) t;

PROMPT == R05 (fenêtrage) · Les trois meilleurs mois de chaque site en chiffre d'affaires
SELECT * FROM (
  SELECT a.ville, TO_CHAR(t.debut, 'YYYY-MM') AS mois, SUM(r.montant) AS ca,
         RANK() OVER (PARTITION BY a.ville ORDER BY SUM(r.montant) DESC) AS rang
  FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
  WHERE r.statut = 'CONFIRMEE' GROUP BY a.ville, TO_CHAR(t.debut, 'YYYY-MM'))
WHERE rang <= 3 ORDER BY ville, rang;

PROMPT == R06 (fenêtrage, LAG) · Évolution mensuelle du nombre d'opérations passées en 2026
SELECT mois, nb, nb - LAG(nb) OVER (ORDER BY mois) AS ecart,
       ROUND(100 * (nb / LAG(nb) OVER (ORDER BY mois) - 1), 1) AS evolution_pct
FROM (SELECT TO_CHAR(date_reservation, 'YYYY-MM') AS mois, COUNT(*) AS nb FROM reservation
      WHERE date_reservation >= DATE '2026-01-01' AND date_reservation < DATE '2027-01-01'
      GROUP BY TO_CHAR(date_reservation, 'YYYY-MM')) ORDER BY mois;

PROMPT == R07 · Taux de remplissage par site et catégorie
SELECT a.ville, t.code_categorie, SUM(t.capacite) AS places, SUM(t.places_confirmees) AS vendues,
       ROUND(100 * SUM(t.places_confirmees) / SUM(t.capacite), 1) AS remplissage_pct
FROM trajet t JOIN agence a ON a.id_agence = t.id_agence
GROUP BY a.ville, t.code_categorie ORDER BY a.ville, t.code_categorie;

PROMPT == R08 (ROLLUP) · Taux d'annulation par site et au total
SELECT CASE GROUPING(a.ville) WHEN 1 THEN 'TOTAL' ELSE a.ville END AS ville, COUNT(*) AS operations,
       SUM(CASE r.statut WHEN 'ANNULEE' THEN 1 ELSE 0 END) AS annulees,
       ROUND(100 * AVG(CASE r.statut WHEN 'ANNULEE' THEN 1 ELSE 0 END), 2) AS annulation_pct
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
GROUP BY ROLLUP (a.ville) ORDER BY GROUPING(a.ville), a.ville;

PROMPT == R09 · Les cinq trajets multi-étapes confirmés les plus chers qui traversent les trois sites
SELECT r.id_groupe, COUNT(*) AS etapes, SUM(r.montant) AS total,
       LISTAGG(a.ville, ' > ') WITHIN GROUP (ORDER BY t.debut) AS itineraire
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
WHERE r.id_groupe IS NOT NULL AND r.statut = 'CONFIRMEE'
GROUP BY r.id_groupe HAVING COUNT(DISTINCT t.id_agence) = 3
ORDER BY total DESC, r.id_groupe FETCH FIRST 5 ROWS ONLY;

PROMPT == R10 · Le pic « départs en vacances » : que pèse la journée record face à une journée moyenne, et à quelles heures ?
WITH jour AS (SELECT TRUNC(date_reservation) AS j, COUNT(*) AS n FROM reservation GROUP BY TRUNC(date_reservation)),
     pic  AS (SELECT j, n FROM jour ORDER BY n DESC FETCH FIRST 1 ROW ONLY)
SELECT TO_CHAR(r.date_reservation, 'HH24') || ' h' AS heure, COUNT(*) AS operations,
       ROUND(COUNT(*) / 60, 1) AS par_minute,
       MAX(pic.n) AS total_jour, ROUND(MAX(pic.n) / (SELECT AVG(n) FROM jour WHERE j <> (SELECT j FROM pic)), 1) AS fois_moyenne
FROM reservation r JOIN pic ON TRUNC(r.date_reservation) = pic.j
GROUP BY TO_CHAR(r.date_reservation, 'HH24') ORDER BY operations DESC FETCH FIRST 5 ROWS ONLY;
EXIT

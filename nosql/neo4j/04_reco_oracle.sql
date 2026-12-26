-- L7 · la même recommandation que 03_recommandation.cypher, en SQL dans Oracle (auto-jointures de RESERVATION).
-- Compte COVOIT. &1 = id_passager, remplacé par lancer_nosql.py.
SET TIMING ON
COLUMN categorie FORMAT A16
SELECT * FROM (
  SELECT reco.id_trajet AS trajet, a.ville AS site, t.code_categorie AS categorie,
         TO_CHAR(t.debut, 'YYYY-MM-DD HH24:MI') AS depart, t.capacite - t.places_confirmees AS places_libres,
         COUNT(DISTINCT autre.id_passager) AS covoitureurs, SUM(autre.en_commun) AS score
  FROM (SELECT r2.id_passager, COUNT(DISTINCT r1.id_trajet) AS en_commun
          FROM reservation r1 JOIN reservation r2 ON r2.id_trajet = r1.id_trajet
         WHERE r1.id_passager = &1 AND r2.id_passager <> &1 AND r1.statut = 'CONFIRMEE' AND r2.statut = 'CONFIRMEE'
         GROUP BY r2.id_passager) autre
  JOIN reservation reco ON reco.id_passager = autre.id_passager AND reco.statut = 'CONFIRMEE'
  JOIN trajet t ON t.id_trajet = reco.id_trajet
  JOIN agence a ON a.id_agence = t.id_agence
  WHERE t.debut >= DATE '2026-07-08' AND t.places_confirmees < t.capacite
    AND NOT EXISTS (SELECT 1 FROM reservation m WHERE m.id_passager = &1 AND m.id_trajet = reco.id_trajet AND m.statut = 'CONFIRMEE')
  GROUP BY reco.id_trajet, a.ville, t.code_categorie, t.debut, t.capacite, t.places_confirmees
  ORDER BY score DESC, trajet) WHERE ROWNUM <= 5;

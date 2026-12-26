// L7 · Neo4j : « les passagers qui ont voyagé avec vous partent aussi sur… »  Paramètre $id (lancer_nosql.py).
// Deux sauts : mes trajets -> mes covoitureurs -> leurs départs en vacances qui ont encore des places.
MATCH (n) WHERE n:Passager OR n:Trajet OR n:Site
RETURN labels(n)[0] AS etiquette, count(*) AS noeuds ORDER BY etiquette;
MATCH (:Passager)-[r:A_RESERVE]->(:Trajet) RETURN count(r) AS reservations_confirmees;

MATCH (moi:Passager {id: $id})-[:A_RESERVE]->(t:Trajet)<-[:A_RESERVE]-(autre:Passager)
WITH moi, autre, count(DISTINCT t) AS en_commun
MATCH (autre)-[:A_RESERVE]->(reco:Trajet)-[:PART_DE]->(s:Site)
WHERE reco.debut >= datetime('2026-07-08T00:00:00') AND reco.places_confirmees < reco.capacite
  AND NOT (moi)-[:A_RESERVE]->(reco)
RETURN reco.id AS trajet, s.ville AS site, reco.categorie AS categorie, toString(reco.debut) AS depart,
       reco.capacite - reco.places_confirmees AS places_libres, count(DISTINCT autre) AS covoitureurs, sum(en_commun) AS score
ORDER BY score DESC, trajet LIMIT 5;

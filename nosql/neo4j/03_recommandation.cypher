// L7 · Neo4j : « les passagers qui ont voyagé avec vous partent aussi sur… »  Paramètre $id (lancer_nosql.py).
// Deux sauts : mes trajets passés -> mes covoitureurs -> leurs trajets à venir qui ont encore des places.
// « Passé » et « à venir » se lisent par rapport au 08/07/2026, jour du pic : l'historique ne compte que les départs antérieurs.
// Classement : 1) score de covoiturage (trajets partagés avec ceux qui les ont réservés) ;
//              2) affinité : combien de mes trajets passés ont le même site ET la même catégorie que le trajet proposé ;
//              3) le départ le plus proche.
// Le graphe est peu dense (1,2 passager par trajet) : sans l'affinité, presque tous les scores valent 1 et l'ordre
// ne dépendrait que du numéro de trajet.
MATCH (moi:Passager {id: $id})-[:A_RESERVE]->(t:Trajet)<-[:A_RESERVE]-(autre:Passager)
WHERE t.debut < datetime('2026-07-08T00:00:00')
WITH moi, autre, count(DISTINCT t) AS en_commun
MATCH (autre)-[:A_RESERVE]->(reco:Trajet)-[:PART_DE]->(s:Site)
WHERE reco.debut >= datetime('2026-07-08T00:00:00') AND reco.places_confirmees < reco.capacite
  AND NOT (moi)-[:A_RESERVE]->(reco)
WITH moi, reco, s, count(DISTINCT autre) AS covoitureurs, sum(en_commun) AS score
OPTIONAL MATCH (moi)-[:A_RESERVE]->(h:Trajet)-[:PART_DE]->(s)
  WHERE h.categorie = reco.categorie AND h.debut < datetime('2026-07-08T00:00:00')
WITH reco, s, covoitureurs, score, count(DISTINCT h) AS affinite
RETURN reco.id AS trajet, s.ville AS site, reco.categorie AS categorie, toString(reco.debut) AS depart,
       reco.capacite - reco.places_confirmees AS places_libres, covoitureurs, score, affinite
ORDER BY score DESC, affinite DESC, reco.debut, trajet LIMIT 5;

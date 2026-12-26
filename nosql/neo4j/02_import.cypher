// L7 · Neo4j : import par LOAD CSV des fichiers exportés d'Oracle (copiés dans le dossier import du conteneur).
// Trajets : ceux qui ont une réservation confirmée, et tous ceux qui partent à partir du 01/07/2026.
LOAD CSV WITH HEADERS FROM 'file:///trajets.csv' AS l
CALL { WITH l
  MATCH (s:Site {id: toInteger(l.id_agence)})
  CREATE (:Trajet {id: toInteger(l.id_trajet), categorie: l.categorie, debut: datetime(l.debut),
                   capacite: toInteger(l.capacite), places_confirmees: toInteger(l.places_confirmees)})-[:PART_DE]->(s)
} IN TRANSACTIONS OF 10000 ROWS;

// Réservations confirmées seulement. Le passager n'est qu'un identifiant : ni nom, ni courriel, ni téléphone.
LOAD CSV WITH HEADERS FROM 'file:///reservations.csv' AS l
CALL { WITH l
  MERGE (p:Passager {id: toInteger(l.id_passager)})
  WITH p, l MATCH (t:Trajet {id: toInteger(l.id_trajet)})
  CREATE (p)-[:A_RESERVE {nb_places: toInteger(l.nb_places)}]->(t)
} IN TRANSACTIONS OF 10000 ROWS;

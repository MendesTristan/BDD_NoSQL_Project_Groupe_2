// L7 · Neo4j : graphe passagers - trajets - sites, pour la recommandation.  cypher-shell.
// Le conteneur covoit-neo4j est recréé à chaque lancement : le graphe part vide.
CREATE CONSTRAINT covoit_passager IF NOT EXISTS FOR (p:Passager) REQUIRE p.id IS UNIQUE;
CREATE CONSTRAINT covoit_trajet IF NOT EXISTS FOR (t:Trajet) REQUIRE t.id IS UNIQUE;
CREATE CONSTRAINT covoit_site IF NOT EXISTS FOR (s:Site) REQUIRE s.id IS UNIQUE;
CREATE (:Site {id: 2, ville: 'Rennes'}), (:Site {id: 3, ville: 'Bordeaux'}), (:Site {id: 4, ville: 'Grenoble'});

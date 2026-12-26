# L7 · NoSQL : deux moteurs, deux besoins réels

MongoDB sert déjà au L6 (réservations shardées par site). Le L7 ajoute deux moteurs, chacun pour un besoin que
nos données font apparaître.

Lancement : `python executer.py redis neo4j`, une fois les étapes Oracle 00 à 02 faites (ajouter
`--conteneur NOM` si la base n'est pas dans `oracle-bdd`). Comme le cluster MongoDB du L6, chaque moteur a son
conteneur, recréé à chaque lancement (`covoit-redis`, `covoit-neo4j`), à partir des images du kit (`redis:8`,
`neo4j:5.26-community`). Code : `nosql/lancer_nosql.py`, `nosql/redis/`, `nosql/neo4j/`.

Les données viennent d'Oracle après le traitement des défauts (L2) : seules les opérations valides en sortent, et
aucun nom, courriel ni téléphone (minimisation des données personnelles).

## Redis · tenir le pic des départs en vacances (`resultats/redis.txt`)

**Besoin.** Au pic (C4 : 11 983 opérations le 08/07/2026), beaucoup de passagers consultent les mêmes trajets et
veulent bloquer une place le temps de payer, sans que deux d'entre eux obtiennent la dernière place.

**Modèle orienté requêtes.**

| Clé | Type | Contenu | Durée de vie |
|---|---|---|---|
| `covoit:libres:<id_trajet>` | chaîne | places libres connues d'Oracle au chargement du cache | jusqu'au rechargement |
| `covoit:blocages:<id_trajet>` | ensemble trié | membre `<id_passager>:<places>`, score = fin du blocage (ms) | celle du dernier blocage |

`nosql/redis/bloquer.lua` retire les blocages échus, compare les places bloquées aux places libres, puis bloque.
Redis exécute le script d'un seul tenant : il n'y a pas de lecture puis d'écriture séparées, donc pas de mise à jour
perdue (l'anomalie reproduite en L4). La vente définitive reste dans Oracle (`pkg_reservation`), qui revérifie la
capacité sous verrou.

**Mesures.**

| Essai | Résultat |
|---|---|
| Chargement du cache (trajets partant du 08 au 14/07/2026) | 3 360 trajets, 5 332 places libres, 0,38 s |
| Ruée : 500 demandes d'une place, mélangées, sur 50 trajets qui ont 90 places libres | 90 acceptées, 410 refusées, 0 trajet en sur-réservation |
| Blocage non payé de 1,5 s sur un trajet à 1 place | le second passager est refusé, puis accepté 2 s plus tard |
| Blocage de 10 min puis blocage de 1 s sur un trajet à 2 places | 1,5 s plus tard, seule la place du blocage court est revenue |
| Débit : 20 000 blocages envoyés en flux | environ 31 000 par seconde, client compris |
| Minute la plus chargée de nos données (08/07/2026 à 15:53) | 19 opérations, soit 0,3 par seconde |
| Mémoire utilisée | 2,3 Mo |

Lecture honnête : à notre volume, Oracle suffirait aussi. Redis se justifie par les consultations du pic, bien plus
nombreuses que les ventes, et par l'expiration automatique des blocages : aucune tâche de purge à écrire.

## Neo4j · recommander des trajets (`resultats/neo4j.txt`)

**Besoin.** « Les passagers qui ont voyagé avec vous partent aussi sur… » : un parcours à deux sauts (mes trajets →
mes covoitureurs → leurs trajets à venir qui ont encore des places).

**Modèle.**
`(:Passager {id})-[:A_RESERVE {nb_places}]->(:Trajet {id, categorie, debut, capacite, places_confirmees})-[:PART_DE]->(:Site {id, ville})`.
Le passager n'est qu'un identifiant. Import par `LOAD CSV` (`nosql/neo4j/02_import.cypher`) : 244 779 trajets,
20 269 passagers et 253 941 réservations confirmées (= C3), en 47,5 s.

**Mesures** (passager 4822, celui qui a le plus de trajets confirmés : 31 ; seconde exécution) :

| Moteur | Requête | Temps côté serveur |
|---|---|---|
| Neo4j | `nosql/neo4j/03_recommandation.cypher` (motif à deux sauts) | 2 ms + 11 ms |
| Oracle | `nosql/neo4j/04_reco_oracle.sql` (trois auto-jointures de RESERVATION) | 0,11 s |

Les deux moteurs rendent exactement les mêmes cinq trajets : la requête Cypher est vérifiée par le SQL. L'écart de
temps vient de la forme de la requête : Neo4j suit les relations à partir d'un seul passager, Oracle joint
RESERVATION trois fois avec elle-même.

## Erreur corrigée, limites et pistes

**Erreur corrigée dans `bloquer.lua`.** La première version donnait à la clé des blocages la durée du *dernier*
blocage posé (`PEXPIRE` avec la durée reçue). Essai : le passager A bloque une place pour 10 minutes, puis B bloque la
seconde pour 1 seconde. 1,5 s plus tard, la clé avait disparu avec les deux blocages. C et D obtenaient alors les
deux places, alors que A croyait toujours tenir la sienne. Correction : la clé vit jusqu'à la fin du blocage qui
finit le plus tard (le plus grand score de l'ensemble trié). L'essai fait désormais partie de la sortie (section
3 bis) et l'étape échoue s'il ne passe pas.

**Limites assumées.**

| Limite | Conséquence | Piste |
|---|---|---|
| Le cache `covoit:libres` est chargé une fois depuis Oracle | une vente ou une annulation faite dans Oracle n'y est pas reportée : le cache vieillit | après chaque `COMMIT` du package, décrémenter la clé et retirer le blocage du passager (script `confirmer.lua`) ; ou recharger la clé du trajet à chaque vente |
| La ruée est envoyée par un seul client, en file | elle montre le contrôle de capacité, pas la concurrence entre clients | lancer plusieurs `redis-cli` en parallèle, comme les deux sessions du L4 ; Redis exécute de toute façon chaque script d'un seul tenant |
| « Oracle suffirait à notre volume » n'est pas mesuré | l'argument reste qualitatif | mesurer le débit du package Oracle (`SELECT … FOR UPDATE` puis insertion) sur les mêmes 20 000 demandes |
| Le graphe est très peu dense : 1,2 passager par trajet en moyenne, et seulement 28 couples de passagers ont voyagé ensemble au moins deux fois | pour le passager 4822, les 5 trajets recommandés ont tous un score de 1 : leur ordre ne vient que du numéro de trajet | compléter le score par les préférences du passager (ses sites et catégories les plus fréquents), ou recommander les trajets des passagers qui réservent les mêmes catégories |
| La comparaison de temps entre Neo4j et Oracle n'est pas à armes égales | Oracle n'a pas d'index sur `reservation.id_trajet` (L5 n'indexe que `id_passager`), et `SET TIMING` compte l'aller-retour du client | refaire la mesure Oracle avec un index sur `reservation (id_trajet, statut, id_passager)` |
| La date « à venir » est fixée au 08/07/2026 | la requête ne vieillit pas avec la plateforme | passer la date du jour en paramètre |

## Moteurs écartés

- **Elasticsearch** servirait une recherche plein texte des trajets. Mais nos libellés (« Trajet week-end 1 ») ne
  contiennent rien à chercher. La recherche par site, catégorie, jour et places libres est servie par l'index
  composé d'Oracle (Q2 du L5 : 3 369 → 44 blocs).
- **Cassandra** conviendrait à un historique massif de consultations, que nos données ne contiennent pas.

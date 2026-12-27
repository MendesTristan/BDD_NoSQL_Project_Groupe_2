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
| Chargement du cache (trajets partant du 08 au 14/07/2026) | 3 360 trajets, 5 332 places libres, 0,34 s |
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
mes covoitureurs → leurs trajets à venir qui ont encore des places). « Passé » et « à venir » se lisent par rapport au
08/07/2026 : l'historique du passager (trajets partagés et affinité) ne compte que les départs antérieurs.

**Modèle.**
`(:Passager {id})-[:A_RESERVE {nb_places}]->(:Trajet {id, categorie, debut, capacite, places_confirmees})-[:PART_DE]->(:Site {id, ville})`.
Le passager n'est qu'un identifiant. Import par `LOAD CSV` (`nosql/neo4j/02_import.cypher`) : 244 779 trajets,
20 269 passagers et 253 941 réservations confirmées (= C3), en 53,6 s.

**Classement.** Trois critères, dans l'ordre :
1. le **score de covoiturage** : le nombre de trajets partagés avec les passagers qui ont réservé le trajet proposé ;
2. l'**affinité** : combien de mes trajets passés ont le même site et la même catégorie que le trajet proposé ;
3. le **départ le plus proche**.

La première version s'arrêtait au score. Comme le graphe est peu dense (voir les limites), tous les trajets proposés
au passager 4822 avaient un score de 1, et leur ordre ne venait que de leur numéro. Avec l'affinité, ses
destinations habituelles passent devant : 8 départs passés en « Grenoble week-end », 6 en « Grenoble vacances ». Le
départ le plus proche départage ensuite les égalités, au lieu du numéro de trajet. Résultat : 169222, 203815, 127352,
31839, 24042 (voir la vérification ci-dessous pour la version d'origine).

**Mesures** (passager 4822, celui qui a le plus de trajets confirmés : 31 ; chaque mesure suit une première
exécution) :

| Moteur | Requête | Temps côté serveur | Blocs lus |
|---|---|---|---|
| Neo4j | `nosql/neo4j/03_recommandation.cypher` (motif à deux sauts) | 2 ms + 35 ms | — |
| Oracle, base après L5 (pas d'index sur `reservation.id_trajet`) | `nosql/neo4j/04_reco_oracle.sql` (trois auto-jointures de RESERVATION) | 0,12 s | 3 237 |
| Oracle, avec un index `(id_trajet, statut, id_passager)` | même requête | 0,07 s | 1 593 |

Les deux moteurs rendent exactement les mêmes cinq trajets, dans le même ordre : la requête Cypher est vérifiée
par le SQL.

**Lecture honnête de la comparaison.** L'index divise par deux les blocs lus par Oracle (3 237 → 1 593) et
le temps passe de 0,12 à 0,07 s : à ce volume, les blocs sont déjà en mémoire, et la requête reste sous 0,15 s dans
les deux cas. Neo4j répond en une quarantaine de millisecondes. L'écart vient de la forme de la requête, pas de l'absence d'index : Neo4j suit les
relations à partir d'un seul passager, alors qu'Oracle joint RESERVATION trois fois avec elle-même. À notre volume,
Oracle suffit donc aussi. Neo4j se justifie si la recommandation s'étend à trois sauts ou plus (les covoitureurs de
mes covoitureurs) : chaque saut ajoute une auto-jointure en SQL, et seulement une relation à suivre dans le graphe.
L'index de mesure est supprimé après l'essai : il n'appartient pas au modèle.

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
| La ruée est envoyée par un seul client, en file | elle montre le contrôle de capacité, pas la concurrence entre clients | essai complémentaire à 16 clients ci-dessous |
| « Oracle suffirait à notre volume » n'est pas mesuré | l'argument reste qualitatif | mesurer le débit du package Oracle (`SELECT … FOR UPDATE` puis insertion) sur les mêmes 20 000 demandes |
| Le graphe est très peu dense : 1,2 passager par trajet en moyenne, et seulement 28 couples de passagers ont voyagé ensemble au moins deux fois | le score de covoiturage départage mal les trajets : 1 pour tous ceux proposés au passager 4822 | **traité** : affinité et départ le plus proche ajoutés au classement (voir plus haut) |
| La comparaison avec Oracle se faisait sans index sur `reservation.id_trajet` | Oracle était peut-être désavantagé | **traité** : mesure refaite avec un index, en blocs lus ; le temps ne change pas (voir plus haut) |
| La date « à venir » est fixée au 08/07/2026 | la requête ne vieillit pas avec la plateforme | passer la date du jour en paramètre |

## Moteurs écartés

- **Elasticsearch** servirait une recherche plein texte des trajets. Mais nos libellés (« Trajet week-end 1 ») ne
  contiennent rien à chercher. La recherche par site, catégorie, jour et places libres est servie par l'index
  composé d'Oracle (Q2 du L5 : 3 382 → 44 blocs).
- **Cassandra** conviendrait à un historique massif de consultations, que nos données ne contiennent pas.

## Vérification indépendante du L7 · Hajji Wajdi

La [relance du 27 décembre](../resultats/L7_verification_wajdi.txt) sur une base neuve
(étapes 00, 01, 02 et 08, puis Redis et Neo4j) retrouve les mêmes capacités et le même classement.
Le débit Redis atteint 19 782 appels/s. Neo4j affiche 3 + 56 ms et Oracle 140 puis 190 ms.
Les temps varient entre machines. Les chiffres du rapport restent ceux des captures du premier essai.

### Dernière place avec 16 clients

Lancer `python nosql/test_concurrence_redis.py` avec Docker. Le test démarre un conteneur Redis 8
sans réseau, charge le script Lua du projet et initialise le trajet 5456 avec une place comme dans
l’essai d’expiration. Seize processus attendent le même signal avant de lancer chacun un `redis-cli`
avec un identifiant distinct. Le script exige une réponse 0, quinze réponses −1 et un seul membre
dans l’ensemble trié (`ZCARD`). Ces trois conditions sont vérifiées le 27/12/2026. Le conteneur est
ensuite supprimé. Cet essai ne couvre pas une modification simultanée du stock dans Oracle.

### Contrôle des données et du classement

Depuis la racine, lancer `python nosql/verifier_l7.py` (bibliothèque standard, sans Docker).
Le script lit le ZIP, fusionne les passagers par courriel normalisé comme en L2 et filtre les réservations
valides confirmées. Il retrouve les 5 332 places libres de la semaine et les 90 places des 50 trajets
testés. Il vérifie la capacité théorique, sans simuler les expirations ni mesurer le débit de Redis.

Pour le passager 4822, le script recalcule les cinq premiers trajets et compare, rang par rang,
identifiant, places libres, score et affinité avec les trois sorties de `resultats/neo4j.txt`.
Un écart arrête le contrôle. La date du 8 juillet filtre les candidats en SQL et en Cypher.
Les trajets communs et l’affinité utilisent en revanche les 31 trajets confirmés, dont six départs à venir.

| Calcul du score et de l’affinité | Trajets proposés dans l’ordre | Affinités |
|---|---|---|
| 31 confirmations (sorties enregistrées) | 169222, 31839, 24042, 231476, 178249 | 8, 8, 8, 8, 8 |
| 25 départs antérieurs au 08/07/2026 (variante Python) | 169222, 203815, 127352, 31839, 24042 | 8, 8, 8, 6, 6 |

Pour présenter la recommandation comme fondée sur les voyages passés, il faudrait filtrer aussi les
trajets communs et ceux de l’affinité dans les deux requêtes. La variante conserve le même stock final
et les mêmes réservations candidates. Elle isole l’effet du filtre sans reconstituer les ventes connues au 8 juillet.

### Suite donnée (27/12/2026)

Le filtre est appliqué : dans `03_recommandation.cypher` comme dans `04_reco_oracle.sql`, les trajets partagés et
l'affinité ne comptent plus que les départs antérieurs au 08/07/2026. Relance complète du même jour : Neo4j, Oracle
sans index et Oracle avec index donnent 169222, 203815, 127352, 31839, 24042, avec les affinités 8, 8, 8, 6, 6, soit
la variante calculée ci-dessus. `nosql/verifier_l7.py` compare désormais les trois sorties à ce classement, et garde
la première version (31 trajets) comme point de comparaison.

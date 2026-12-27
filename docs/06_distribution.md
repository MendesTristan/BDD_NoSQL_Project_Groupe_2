# L6 · Distribution

Scripts : [`sql/10_distribution.sql`](../sql/10_distribution.sql) (avec [`sql/_fragment.sql`](../sql/_fragment.sql)), [`sql/11_panne_site.sql`](../sql/11_panne_site.sql), lancés par `python executer.py 10 11` après les étapes 00 à 09 ; MongoDB : [`nosql/lancer_nosql.py`](../nosql/lancer_nosql.py) et [`nosql/mongo/`](../nosql/mongo/), lancés par `python executer.py mongo` (Docker et l'image `mongo:7` ; le conteneur Oracle doit tourner, les réservations en sont exportées).
Sorties : [`resultats/10_distribution.txt`](../resultats/10_distribution.txt), [`resultats/11_panne_site.txt`](../resultats/11_panne_site.txt), [`resultats/mongo.txt`](../resultats/mongo.txt).

## 1. Répartition mesurée

| Site | Passagers rattachés | Trajets | Réservations | Part | Réservations d'un passager d'un autre site |
|---|---:|---:|---:|---:|---:|
| Bordeaux | 9 450 | 157 771 | 125 351 | 45,5 % | 7 547 |
| Rennes | 6 426 | 109 351 | 88 160 | 32,0 % | 5 932 |
| Grenoble | 4 394 | 75 735 | 61 983 | 22,5 % | 5 019 |
| Total | 20 270 | 342 857 | 275 494 | | 18 498 (6,7 %) |

93,3 % des réservations relient un passager et un trajet du même site : fragmenter par site garde la plupart des jointures locales. En revanche, 1 890 des 2 661 opérations groupées engagent plusieurs sites : elles deviennent des transactions distribuées.

## 2. Fragmentation Oracle

| Table | Fragmentation | Prédicat (contrainte CHECK sur chaque site) | Justification |
|---|---|---|---|
| TRAJET | horizontale primaire | `id_agence = site` (`CK_FRAG_TRAJET`) | un trajet part d'un seul site (RG06) |
| RESERVATION | horizontale dérivée de TRAJET | réservations des trajets du site (semi-jointure) ; clé étrangère locale vers TRAJET | le site d'une réservation est celui de son trajet (RG15) |
| PASSAGER | horizontale primaire | `id_agence = site` (`CK_FRAG_PASSAGER`) | un passager est rattaché à un seul site (RG03) ; ses données personnelles restent sur ce site |
| AGENCE, CATEGORIE | réplication sur chaque site | | 4 lignes et 4 lignes, stables, lues par toutes les requêtes |

Mise en œuvre : un schéma par site (`COVOIT_RENNES`, `COVOIT_BORDEAUX`, `COVOIT_GRENOBLE`) ; le siège (`COVOIT`) n'y accède que par les liens `LIEN_RENNES`, `LIEN_BORDEAUX` et `LIEN_GRENOBLE`, et reconstruit chaque table par une vue globale (`V_PASSAGER_GLOBAL`, `V_TRAJET_GLOBAL`, `V_RESERVATION_GLOBAL`, réunion `UNION ALL` des trois fragments). Les droits de lecture donnés aux sites pour la copie initiale sont retirés juste après.

Il n'y a pas de clé étrangère de RESERVATION vers PASSAGER sur un site : 6,7 % des réservations sont celles d'un passager rattaché à un autre site. Ce contrôle reste au siège (base centrale, L1).

### Correction de la fragmentation

| Contrôle | PASSAGER | TRAJET | RESERVATION |
|---|---|---|---|
| Complétude : lignes centrales / lignes des fragments | 20 270 / 20 270 | 342 857 / 342 857 | 275 494 / 275 494 |
| Disjonction : clés présentes dans deux fragments | 0 | 0 | 0 |
| Reconstruction : lignes manquantes / en trop (MINUS dans les deux sens) | 0 / 0 | 0 / 0 | 0 / 0 |

Le prédicat est garanti par chaque site : un trajet de Grenoble inséré dans le fragment de Rennes est refusé (`ORA-02290: check constraint (COVOIT_RENNES.CK_FRAG_TRAJET) violated`, `ORA-02063: preceding line from LIEN_RENNES`).

### Requêtes distribuées

- **C5 sur la vue globale** : le même chiffre d'affaires que sur la base centrale (Bordeaux 3 498 647, Grenoble 1 746 325, Rennes 2 473 852). Le plan montre trois opérations `REMOTE` : le filtre `statut = 'CONFIRMEE'` est exécuté sur chaque site, mais la somme est calculée au siège.
- **C5 réécrit pour agréger sur chaque site** : le `SUM` figure dans le SQL distant, chaque site renvoie une ligne. Volume reçu par le siège (statistique `bytes received via SQL*Net from dblink`) : **1 937 058 octets** par la vue globale, **1 800 octets** en agrégeant sur les sites. Les requêtes de pilotage du siège sont donc écrites pour faire le travail sur les sites.
- **Requête d'un site** : l'agent de Rennes n'utilise que `LIEN_RENNES` (88 160 réservations).
- **Requête qui traverse les sites** : l'historique du passager 4822, rattaché à Grenoble, réunit 29 réservations de Grenoble, 3 de Rennes et 2 de Bordeaux ; elle interroge les trois sites.

## 3. Panne d'un site et reprise

La panne est celle du site de Grenoble vue du siège : le lien `LIEN_GRENOBLE` est redirigé vers un port où rien n'écoute. Les données du site restent intactes, comme sur un serveur arrêté.

| Moment | Ce qui se passe | Mesure |
|---|---|---|
| Régime normal | opération groupée GTEST1 sur Rennes et Grenoble, validée en une transaction distribuée (validation en deux phases) | les deux étapes sont visibles dans la vue globale |
| Panne | la vue globale est indisponible tout entière | `ORA-12541: Cannot connect. No listener` |
| Panne | mode dégradé : Rennes et Bordeaux répondent | 88 160 et 125 351 réservations |
| Panne | opération groupée GTEST2 sur Rennes et Grenoble : l'étape de Rennes est écrite, celle de Grenoble échoue, la transaction est annulée | 0 étape de GTEST2 reste à Rennes |
| Panne | la réservation destinée à Grenoble est mise en file au siège (`FILE_REPRISE`) | 1 réservation en attente |
| Panne | le site de Grenoble continue de servir ses propres agents (autonomie locale) | une réservation enregistrée localement |
| Reprise | le lien est rétabli ; la file est rejouée sur Grenoble et vidée dans la même transaction distribuée | 1 réservation rejouée, file vide |
| Reprise | la vue globale est de nouveau complète : elle contient la réservation locale et celle de la file | 0 transaction en doute (`DBA_2PC_PENDING`) |

Les réservations de test (identifiants -1101 à -1105) sont supprimées à la fin : les fragments retrouvent leurs 275 494 lignes.

Erreur rencontrée : un bloc PL/SQL qui cite un objet distant en SQL statique ne compile même pas quand le site est injoignable (`ORA-04052: error occurred when looking up remote object COVOIT_GRENOBLE.RESERVATION@LIEN_GRENOBLE`, suivi de `ORA-12541`). Toute la procédure serait alors refusée, y compris pour les sites disponibles. Les écritures vers un site qui peut être en panne passent donc par du SQL dynamique.

## 4. Collection MongoDB shardée

Cluster de cinq conteneurs `mongo:7`, recréé à chaque lancement : un serveur de configuration, un shard par site (`rs_rennes`, `rs_bordeaux`, `rs_grenoble`) et un routeur `mongos`. La collection `covoit.reservations` reçoit les 275 494 réservations valides exportées d'Oracle, chacune avec son trajet (libellé, catégorie, départ) et l'identifiant du passager, sans nom, courriel ni téléphone (minimisation).

### Choix de la clé de sharding

| Clé candidate | Valeurs distinctes | Valeur la plus fréquente | Conséquence |
|---|---:|---:|---|
| `site` seul | 3 | 125 351 (45,5 %) | au plus trois morceaux, impossibles à découper : un morceau géant par site |
| `date_reservation` | croissante | 11 983 réservations le 08/07/2026 (C4) | toutes les écritures du pic iraient sur le dernier morceau, donc sur un seul shard |
| `_id` haché | 275 494 | 1 | répartition égale, mais aucune requête par site ou par trajet n'est ciblée |
| **`{ site, id_trajet }` avec une zone par site** | 226 730 trajets | 4 | **retenue** : chaque site sur son shard, morceaux découpables à l'intérieur d'un site |

Comparaison mesurée sur les mêmes documents, avec la collection témoin `reservations_hachees` (clé `{ _id: "hashed" }`) :

| | `reservations` `{ site, id_trajet }` + zones | `reservations_hachees` `{ _id: "hashed" }` |
|---|---|---|
| Répartition rs_bordeaux / rs_grenoble / rs_rennes | 45,5 % / 22,5 % / 32,0 % | 33,3 % / 33,4 % / 33,3 % |
| Passagers d'un trajet (manifeste du conducteur) | **SINGLE_SHARD** (rs_rennes) | SHARD_MERGE (3 shards) |
| Réservations confirmées de Rennes (agent du site) | **SINGLE_SHARD** (rs_rennes, 81 326 documents) | SHARD_MERGE (3 shards) |
| Une réservation par son identifiant | SHARD_MERGE (3 shards) | **SINGLE_SHARD** |
| Historique d'un passager (4822) | SHARD_MERGE (3 shards) | SHARD_MERGE (3 shards) |

Nous retenons `{ site: 1, id_trajet: 1 }` avec une zone par site. C'est le même critère que la fragmentation Oracle : les requêtes d'un site et le manifeste d'un trajet ne touchent qu'un shard, et les réservations d'un site restent sur le shard de ce site. Le prix est une charge inégale : le shard de Bordeaux porte 45,5 % des documents et 46,0 % des écritures du jour le plus chargé ; il doit être dimensionné en conséquence. L'historique d'un passager interroge les trois shards avec toutes les clés étudiées, puisqu'un passager réserve sur plusieurs sites.

Erreur rencontrée : avec des zones limitées à chaque site (`{site, MinKey}` à `{site, MaxKey}`), le morceau situé au-delà de Rennes restait sur `rs_grenoble`, et la requête `{ site: "Rennes" }` touchait deux shards (SHARD_MERGE sur rs_grenoble et rs_rennes). Les zones ont été rendues contiguës sur tout l'espace des clés (Bordeaux depuis MinKey, Rennes jusqu'à MaxKey) : la requête est devenue SINGLE_SHARD.

### Panne d'un shard

Le conteneur de `rs_grenoble` est arrêté pendant que le routeur reçoit des requêtes :

| Requête | Pendant la panne | Après la reprise |
|---|---|---|
| Réservations de Rennes (un shard) | 88 160 documents | 88 160 |
| Réservations de Grenoble | échec après 15 à 16 s : `MaxTimeMSExpired` (relance du 27/12) ou `FailedToSatisfyReadPreference` (relance précédente) | 61 983 |
| Historique du passager 4822 (trois shards) | échec `FailedToSatisfyReadPreference` | 34 |
| Le même avec `allowPartialResults` | échec également : le shard n'a plus aucun membre | 34 |

Le ciblage par site protège les autres sites d'une panne. Chaque shard n'a ici qu'un membre ; en production, chaque shard serait un replica set de trois membres, et la perte d'un serveur ne rendrait pas le site indisponible.

## 5. Classement CAP / PACELC

| Choix | En cas de partition (P) : A ou C | Sinon (E) : latence (L) ou cohérence (C) | Justification mesurée |
|---|---|---|---|
| Opération groupée multi-sites (Oracle, validation en deux phases) | **C** : refusée tant qu'un site manque | **C** : chaque validation attend tous les sites | GTEST2 annulée, 0 étape à Rennes |
| Vue globale du siège (Oracle) | **C** : indisponible plutôt que partielle | **C** : lecture synchrone des trois sites | ORA-12541 pendant la panne |
| Activité d'un site sur son fragment (Oracle) | **A** pour ce site : il continue de fonctionner seul | **L** : aucune requête ne sort du site | réservation locale enregistrée à Grenoble pendant la panne |
| File de reprise au siège | **A** : l'opération est acceptée, appliquée plus tard | | 1 réservation rejouée à la reprise |
| MongoDB shardé (lectures et écritures sur le primaire, `w: majority` par défaut) | **C** : le shard sans primaire refuse | **C** : `w: majority` attend la majorité du replica set | FailedToSatisfyReadPreference ; les autres shards répondent |

En résumé : la plateforme est **PC/EC** pour ce qui engage plusieurs sites (l'opération groupée et la vue du siège, où une réservation fausse ou en double coûterait plus cher qu'un refus) et **PA/EL** pour l'activité locale d'un site, qui reste ouverte pendant une panne grâce à l'autonomie des fragments et à la file de reprise. MongoDB pourrait passer en PA/EL requête par requête (`readPreference: "nearest"`, `w: 1`), au prix de lectures éventuellement périmées : ce n'est pas retenu pour les réservations.

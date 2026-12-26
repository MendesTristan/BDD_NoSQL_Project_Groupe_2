# L3 · Normalisation des réservations de covoiturage

## Fichier à plat

Le fichier à plat est produit de deux façons, qui donnent les mêmes 275 494 lignes. Le script Python le produit en CSV. L'étape Oracle [`sql/05_normalisation.sql`](../sql/05_normalisation.sql) le construit en table pour mesurer les dépendances (sortie : [`resultats/05_normalisation.txt`](../resultats/05_normalisation.txt)) ; elle se lance avec `python executer.py 05`.

Depuis la racine du dépôt, lancer `python 03_normalisation.py` (Python 3.10+, sans dépendance externe). Le script lit directement `donnees/donnees_groupe_02.zip` et produit `donnees/groupe_02/operations_a_plat.csv` en UTF-8. Pour choisir un autre emplacement, utiliser `python 03_normalisation.py --sortie operations_a_plat.csv`.

Le fichier produit fait 58 Mo : il n'est pas versionné (`donnees/groupe_02/` est exclu par `.gitignore`), il se régénère en 6 secondes par la commande ci-dessus. Un extrait est conservé dans [`L3_extrait_operations_a_plat.csv`](L3_extrait_operations_a_plat.csv) :

```csv
id_reservation,date_reservation,nb_places,montant,statut,id_groupe,id_passager,nom,prenom,email,telephone,date_inscription,id_site_passager,ville_passager,id_trajet,libelle,categorie,id_site_trajet,ville_trajet,debut,duree_minutes,capacite,prix_unitaire
1,2026-07-08 04:20:32,1,35.00,CONFIRMEE,,12848,Garnier,Lucie,lucie.garnier12848@example.org,0672672030,2021-10-20,3,Bordeaux,1,Trajet week-end 1,week-end,3,Bordeaux,2026-07-09 14:30:00,60,4,35
2,2026-07-08 08:58:25,1,35.00,ANNULEE,,18585,Bertrand,Karim,karim.bertrand18585@example.org,0609462644,2024-12-20,3,Bordeaux,1,Trajet week-end 1,week-end,3,Bordeaux,2026-07-09 14:30:00,60,4,35
267763,2025-02-06 10:58:09,1,31.00,CONFIRMEE,G00001,11449,Dubois,Camille,camille.dubois11449@example.org,0631240286,2022-11-26,4,Grenoble,116889,Trajet domicile-travail 116889,domicile-travail,4,Grenoble,2025-03-09 14:15:00,120,2,31
267764,2025-02-06 10:58:09,1,44.00,CONFIRMEE,G00001,11449,Dubois,Camille,camille.dubois11449@example.org,0631240286,2022-11-26,4,Grenoble,24389,Trajet vacances 24389,vacances,2,Rennes,2026-10-09 21:15:00,60,2,44
```

L'extrait montre la redondance du fichier à plat :
- les deux premières lignes répètent toutes les colonnes du trajet 1, pour deux passagers différents ; la seconde réservation est annulée ;
- les deux dernières lignes forment l'opération groupée G00001 et répètent toutes les données de Camille Dubois ;
- ce groupe engage deux sites : son passager est rattaché à Grenoble, et ses étapes partent de Grenoble puis de Rennes.

Une correction du nom ou du prix devrait être recopiée sur chacune de ces lignes : c'est l'anomalie de mise à jour que la décomposition supprime.

Une ligne représente une réservation valide, confirmée ou annulée. Les 275 798 lignes sources donnent 275 494 lignes à plat et 304 rejets tracés par L2 (152 trajets introuvables, 80 montants négatifs, 72 dates après le départ). Les 23 trajets déjà en sur-réservation sont conservés. Le fichier couvre 20 270 personnes et 226 730 trajets réservés sur les 342 857 trajets du catalogue. Le catalogue complet reste nécessaire pour R01.

Comme en L2, les adresses sont mises en minuscules sans espaces. Pour chaque adresse renseignée, le plus petit identifiant fournit les données du passager. Les 59 personnes sans adresse restent distinctes. Les 60 identifiants fusionnés sont conservés dans PASSAGER_ALIAS. La ville du passager indique son rattachement. Celle du trajet détermine le site de la réservation.

## Dépendances fonctionnelles

Les flèches indiquent qu'une valeur à gauche détermine une seule valeur à droite. Les règles RG03 à RG13 du modèle justifient les dépendances suivantes. Chacune est aussi vérifiée sur les données (section « Preuves mesurées »). Le script contrôle l'unicité des identifiants, la correspondance des villes et le propriétaire des groupes.

| Déterminant | Attributs déterminés |
| --- | --- |
| id_reservation | date_reservation, nb_places, montant, statut, id_groupe, id_passager, id_trajet |
| id_passager | nom, prenom, email, telephone, date_inscription, id_site_passager |
| id_trajet | libelle, categorie, id_site_trajet, debut, duree_minutes, capacite, prix_unitaire |
| id_site_passager | ville_passager |
| ville_passager | id_site_passager |
| id_site_trajet | ville_trajet |
| id_groupe renseigné | id_passager |
| email renseigné | id_passager |

Après la fusion des doublons, l'adresse électronique détermine aussi le passager (0 violation sur le fichier à plat). C'est une seconde clé candidate de PASSAGER, réduite aux passagers qui ont une adresse : les 59 personnes sans adresse en sont exclues. Le modèle L1 la garantit par la contrainte d'unicité `uq_passager_email`, et la clé primaire reste id_passager, toujours renseigné. Dans le fichier à plat, l'adresse n'est pas une clé, puisqu'une personne y apparaît sur plusieurs lignes.

La fermeture de id_reservation contient les 23 colonnes. C'est une clé minimale à un seul attribut. Le couple passager et trajet peut se répéter (RG09). L'adresse électronique est facultative. Le montant est celui de la réservation et aucune règle n'impose de le recalculer à partir du tarif du trajet.

Les valeurs sont atomiques et la clé simple exclut les dépendances partielles. Le fichier est donc en 2NF. Il viole la 3NF car id_passager, par exemple, détermine le nom sans être une superclé. Une correction de nom imposerait de modifier toutes les réservations de cette personne.

## Décomposition en 3NF

| Relation | Clé | Autres attributs |
| --- | --- | --- |
| AGENCE | id_agence | ville |
| PASSAGER | id_passager | nom, prenom, email, telephone, date_inscription, id_agence |
| TRAJET | id_trajet | libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire |
| RESERVATION | id_reservation | date_reservation, nb_places, montant, statut, id_passager, id_trajet, id_groupe facultatif |
| GROUPE_RESERVATION | id_groupe | id_passager |

La projection d'AGENCE est commune aux deux rôles de site. Le modèle L1 ajoute les informations administratives des agences et le référentiel CATEGORIE. Pour les dépendances du tableau, hors celle du groupe, chaque déterminant est une clé de sa relation. Les deux dépendances de ville sont préservées par AGENCE.

La règle de groupe s'applique uniquement aux lignes groupées. En théorie, on peut séparer les réservations individuelles (avec id_passager) des réservations groupées (avec id_groupe, dont on déduit le passager par GROUPE_RESERVATION). Chaque relation obtenue est alors en BCNF pour les dépendances indiquées. En pratique, L1 conserve une table RESERVATION unique et répète le passager pour les lignes groupées. La clé étrangère composée (id_groupe, id_passager) empêche toute divergence avec le propriétaire du groupe. Cette redondance facilite les requêtes par passager sur les deux types de réservation. C'est une seconde dénormalisation assumée : la dépendance id_groupe → id_passager est transitive dans RESERVATION (id_reservation → id_groupe → id_passager). Au sens strict, cette table n'est donc pas en 3NF pour les lignes groupées.

La reconstruction est sans perte. Chaque réservation rejoint exactement un passager et un trajet par leurs clés, puis chaque site par sa clé dans AGENCE. Pour la décomposition théorique, les lignes groupées retrouvent leur passager par id_groupe avant l'union avec les lignes individuelles. Les deux ensembles sont disjoints. Dans L1, une jointure externe sur le groupe conserve les réservations individuelles.

## Preuves mesurées

L'étape Oracle 05 recharge le fichier à plat depuis les CSV, avant la fusion des doublons. Pour chaque dépendance, elle compte les valeurs du déterminant qui ont plus d'une valeur déterminée (0 violation = la dépendance tient).

| Dépendance testée | Violations | Lecture |
| --- | --- | --- |
| id_reservation → toutes les colonnes de l'opération | 0 | clé du fichier |
| id_passager → nom, prénom, email, téléphone, ville, site, inscription | 0 | à extraire dans PASSAGER |
| id_trajet → libellé, catégorie, site, début, durée, capacité, prix | 0 | à extraire dans TRAJET |
| site du trajet → nom et ville de l'agence | 0 | à extraire dans AGENCE |
| ville du passager ↔ site du passager | 0 et 0 | la ville n'est pas stockée dans PASSAGER |
| id_groupe → id_passager (identifiants du fichier) | 8 | les 8 groupes « partagés » sont des doublons d'une même personne |
| id_groupe → id_passager (après fusion) | 0 | la dépendance tient : RG11 |
| id_trajet, nb_places → montant | 0 | vraie sur ces données (montant = prix × places sur les 275 494 lignes), mais aucune règle ne l'impose : non retenue |
| id_groupe → date_reservation | 1 576 | les étapes d'un groupe ne sont pas réservées au même instant |
| nom, prénom → id_passager | 1 996 | des homonymes : le nom n'identifie pas une personne |
| id_passager, id_trajet → id_reservation | 8 | le couple n'est pas une clé : RG09 |

Les trois dernières lignes montrent pourquoi ces candidats ont été écartés.

| Mesure | Résultat |
| --- | --- |
| Place occupée, mêmes données, hors index | 72 Mo à plat, contre 43,3 Mo pour les six tables décomposées |
| Reconstruction par jointure des tables décomposées | 275 494 lignes retrouvées sur 275 494 |
| Compteur `places_confirmees` comparé à la somme des réservations | 0 écart sur 342 857 trajets |

## Dénormalisation du compteur de places

TRAJET.places_confirmees mémorise la somme des nb_places des réservations confirmées du trajet, avec zéro en l'absence de confirmation. Le compteur dépend de la clé du trajet mais duplique une information calculable depuis RESERVATION. Sur le jeu fourni, le calcul donne 308 648 places confirmées. La somme des quatre valeurs C9 donne le même total. Le contrôle par trajet retrouve les 23 dépassements de C7.

Le compteur permet de lire la capacité et l'occupation sur une seule ligne lors d'une réservation. Il évite de refaire une agrégation à chaque demande. En contrepartie, L4 devra mettre à jour le compteur dans la transaction de réservation, y compris en cas d'annulation, de modification du nombre de places ou de changement de trajet. Le verrouillage de la ligne du trajet doit précéder le contrôle de capacité. Un échec doit annuler aussi la modification du compteur.

Le gain est mesuré par l'étape Oracle 05 : elle compte les blocs lus (statistique `session logical reads`) pour la même réponse, calculée avec puis sans le compteur. Chaque lecture est exécutée deux fois et seule la seconde est mesurée.

| Lecture | Avec le compteur | Sans compteur |
| --- | --- | --- |
| Places prises sur un trajet (le plus réservé : 6 places) | 3 blocs | 1 724 blocs sans index sur `reservation.id_trajet` ; 3 blocs avec un index dédié |
| Trajets « vacances » de Bordeaux du 11/07/2026 ayant au moins une place libre (47 trajets) | 3 351 blocs | 5 061 blocs |

Ces mesures sont prises à l'étape 05, sur une base où les index de L5 n'existent pas encore : c'est ce que donne un enchaînement complet des étapes. Pour un seul trajet, le compteur ne gagne rien face à un index dédié sur `reservation (id_trajet, statut, nb_places)` (3 blocs dans les deux cas). Son intérêt est ailleurs :

- **La recherche de places libres.** Sans compteur, il faut sommer les réservations de tous les trajets candidats : 5 061 blocs contre 3 351, sans index dans les deux cas. Surtout, le compteur rend le critère « une place libre » (`capacite - places_confirmees >= 1`) lisible dans la seule table TRAJET. En L5, la requête Q2 en profite : avec l'index `ix_trajet_recherche`, elle tombe à 44 blocs, sans aucune jointure sur les réservations (`docs/05_performance_securite.md`).
- **Le verrouillage.** Le contrôle de capacité verrouille une seule ligne, celle du trajet, avant d'écrire (L4). Avec une somme, il faudrait verrouiller toutes les réservations du trajet, et une nouvelle réservation pourrait se glisser entre la lecture et l'écriture.

Après chargement ou après les essais de L4, cette requête doit retourner zéro écart.

```sql
SELECT COUNT(*) AS ecarts
FROM trajet t
LEFT JOIN (
    SELECT id_trajet, SUM(nb_places) AS places
    FROM reservation
    WHERE statut = 'CONFIRMEE'
    GROUP BY id_trajet
) r ON r.id_trajet = t.id_trajet
WHERE t.places_confirmees <> NVL(r.places, 0);
```

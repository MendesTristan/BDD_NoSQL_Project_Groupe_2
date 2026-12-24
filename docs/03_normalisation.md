# L3 · Normalisation des réservations de covoiturage

## Fichier à plat

Depuis la racine du dépôt, lancer `python 03_normalisation.py` (Python 3.10+, sans dépendance externe). Le script lit directement `donnees/donnees_groupe_02.zip` et produit `donnees/groupe_02/operations_a_plat.csv` en UTF-8. Pour choisir un autre emplacement, utiliser `python 03_normalisation.py --sortie operations_a_plat.csv`.

Une ligne représente une réservation valide, confirmée ou annulée. Les 275 798 lignes sources donnent 275 494 lignes à plat et 304 rejets tracés par L2 (152 trajets introuvables, 80 montants négatifs, 72 dates après le départ). Les 23 trajets déjà en sur-réservation sont conservés. Le fichier couvre 20 270 personnes et 226 730 trajets réservés sur les 342 857 trajets du catalogue. Le catalogue complet reste nécessaire pour R01.

Comme en L2, les adresses sont mises en minuscules sans espaces. Pour chaque adresse renseignée, le plus petit identifiant fournit les données du passager. Les 59 personnes sans adresse restent distinctes. Les 60 identifiants fusionnés sont conservés dans PASSAGER_ALIAS. La ville du passager indique son rattachement. Celle du trajet détermine le site de la réservation.

## Dépendances fonctionnelles

Les flèches indiquent qu'une valeur à gauche détermine une seule valeur à droite. Les règles RG03 à RG13 du modèle justifient les dépendances suivantes. Le script contrôle l'unicité des identifiants, la correspondance des villes et le propriétaire des groupes.

| Déterminant | Attributs déterminés |
| --- | --- |
| id_reservation | date_reservation, nb_places, montant, statut, id_groupe, id_passager, id_trajet |
| id_passager | nom, prenom, email, telephone, date_inscription, id_site_passager |
| id_trajet | libelle, categorie, id_site_trajet, debut, duree_minutes, capacite, prix_unitaire |
| id_site_passager | ville_passager |
| id_site_trajet | ville_trajet |
| id_groupe renseigné | id_passager |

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

La projection d'AGENCE est commune aux deux rôles de site. Le modèle L1 ajoute les informations administratives des agences et le référentiel CATEGORIE. Pour les dépendances ordinaires du tableau, chaque déterminant est une clé de sa relation. Les deux dépendances de ville sont préservées par AGENCE.

La règle de groupe s'applique uniquement aux lignes groupées. En théorie, on peut séparer les réservations individuelles (avec id_passager) des réservations groupées (avec id_groupe, dont on déduit le passager par GROUPE_RESERVATION). Chaque relation obtenue est alors en BCNF pour les dépendances indiquées. En pratique, L1 conserve une table RESERVATION unique et répète le passager pour les lignes groupées. La clé étrangère composée (id_groupe, id_passager) empêche toute divergence avec le propriétaire du groupe. Cette redondance facilite les requêtes par passager sur les deux types de réservation.

La reconstruction est sans perte. Chaque réservation rejoint exactement un passager et un trajet par leurs clés, puis chaque site par sa clé dans AGENCE. Pour la décomposition théorique, les lignes groupées retrouvent leur passager par id_groupe avant l'union avec les lignes individuelles. Les deux ensembles sont disjoints. Dans L1, une jointure externe sur le groupe conserve les réservations individuelles.

## Dénormalisation du compteur de places

TRAJET.places_confirmees mémorise la somme des nb_places des réservations confirmées du trajet, avec zéro en l'absence de confirmation. Le compteur dépend de la clé du trajet mais duplique une information calculable depuis RESERVATION. Sur le jeu fourni, le calcul donne 308 648 places confirmées. La somme des quatre valeurs C9 donne le même total. Le contrôle par trajet retrouve les 23 dépassements de C7.

Le compteur permet de lire la capacité et l'occupation sur une seule ligne lors d'une réservation. Il évite de refaire une agrégation à chaque demande. En contrepartie, L4 devra mettre à jour le compteur dans la transaction de réservation, y compris en cas d'annulation, de modification du nombre de places ou de changement de trajet. Le verrouillage de la ligne du trajet doit précéder le contrôle de capacité. Un échec doit annuler aussi la modification du compteur.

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

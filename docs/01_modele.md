# L1 · Modèle de la plateforme de covoiturage

Groupe 02 · Plateforme de covoiturage (siège à Paris, sites de Rennes, Bordeaux et Grenoble).
Script de création : [`sql/01_modele.sql`](../sql/01_modele.sql) · sortie d'exécution : [`resultats/01_modele.txt`](../resultats/01_modele.txt).

Les chiffres cités viennent de nos fichiers, chargés par [`sql/02_chargement.sql`](../sql/02_chargement.sql).

## 1. Règles de gestion

| N° | Règle | Origine dans les données | Mise en œuvre |
|---|---|---|---|
| RG01 | L'organisation compte un siège (Paris) et trois sites (Rennes, Bordeaux, Grenoble). Une ville accueille au plus une agence. | `agences.csv` : 4 lignes | `ck_agence_role`, `uq_agence_ville` |
| RG02 | Chaque site dépend du siège ; le siège ne dépend d'aucune agence. | rôle `siège` / `site` | `fk_agence_mere` (association réflexive), `ck_agence_hierarchie` |
| RG03 | Un passager est rattaché à un seul site, jamais au siège. | `passagers.csv` : 6 442 à Rennes, 9 481 à Bordeaux, 4 407 à Grenoble | `fk_passager_agence`, `nn_passager_agence`, `ck_passager_site` |
| RG04 | Une personne n'a qu'une ligne : l'adresse électronique est stockée en minuscules, sans espaces, et elle est unique. L'adresse peut manquer. | 60 adresses en double après normalisation, 59 lignes sans adresse | `ck_passager_email`, `uq_passager_email` ; fusion tracée dans `PASSAGER_ALIAS` |
| RG05 | Un numéro de téléphone compte 10 chiffres et commence par 0. | 0 numéro hors format | `ck_passager_telephone` |
| RG06 | Un trajet part d'un seul site et appartient à une seule catégorie parmi quatre (week-end, domicile-travail, événement, vacances). | `trajets.csv` : 342 857 trajets | `fk_trajet_agence`, `ck_trajet_site`, `fk_trajet_categorie` |
| RG07 | Un trajet offre de 1 à 8 places et dure un temps strictement positif. | capacités observées : 1 à 4 | `ck_trajet_capacite`, `ck_trajet_duree` |
| RG08 | Le prix unitaire d'un trajet est positif ou nul. | | `ck_trajet_prix` |
| RG09 | Une réservation relie un passager à un trajet. Elle porte sa date, son nombre de places (1 à 8), son montant et son statut. Un passager peut réserver plusieurs fois le même trajet : la réservation a donc son propre identifiant. | 8 couples (passager, trajet) apparaissent plusieurs fois | `pk_reservation`, `fk_resa_passager`, `fk_resa_trajet`, `ck_resa_places` |
| RG10 | Le montant d'une réservation est positif ou nul ; son statut est `CONFIRMEE` ou `ANNULEE`. | 80 montants négatifs, rejetés | `ck_resa_montant`, `ck_resa_statut` |
| RG11 | Une opération groupée (trajet multi-étapes) appartient à un seul passager : toutes ses réservations sont les siennes. | 8 groupes semblaient partagés entre deux identifiants : c'étaient des doublons de la même personne (RG04) | `pk_groupe`, `fk_resa_groupe` (clé étrangère composée sur `id_groupe, id_passager`) |
| RG12 | Une opération groupée engage au moins deux trajets différents. | 2 661 groupes, de 2 à 4 réservations valides | package `pkg_reservation` (L4) |
| RG13 | Une réservation est passée au plus tard à l'heure de départ du trajet. | 72 réservations postérieures au départ, rejetées | trigger `trg_reservation_regles` (L4) |
| RG14 | Les places confirmées d'un trajet ne dépassent pas sa capacité. | 23 trajets déjà en sur-réservation (C7), conservés et signalés | trigger `trg_reservation_regles` (L4) ; `ANOMALIE_DONNEE` |
| RG15 | Le site d'une réservation est celui de son trajet. Il n'est pas recopié dans la réservation. | définition du sujet | jointure RESERVATION → TRAJET |
| RG16 | Une opération non valide n'est jamais perdue : elle est conservée avec son motif. | 304 opérations non valides (C2) | `RESERVATION_REJETEE`, `ck_rejet_motif` |
| RG17 | Le nombre de places confirmées d'un trajet est tenu à jour à chaque réservation ou annulation. | | `TRAJET.places_confirmees`, `ck_trajet_places`, trigger (L4) |

RG12, RG13, RG14 et RG17 portent sur plusieurs lignes ou plusieurs tables : une contrainte `CHECK` ne peut pas les exprimer. Le livrable L4 les met en œuvre par trigger et par package.

## 2. Traitement des défauts relevés dans les fichiers

| Défaut | Volume | Décision | Justification |
|---|---|---|---|
| Doublons de personnes (casse, espaces dans l'adresse) | 60 | Fusion sur le plus petit identifiant ; l'identifiant source est gardé dans `PASSAGER_ALIAS` | C1 compte des personnes ; aucune donnée n'est retirée sans trace |
| Passager sans adresse électronique | 59 | Conservé, signalé dans `ANOMALIE_DONNEE` | Le sujet compte chacune de ces lignes comme une personne |
| Réservation sur un trajet inexistant | 152 | Rejet tracé | La clé étrangère `fk_resa_trajet` la refuse |
| Montant négatif | 80 | Rejet tracé | La contrainte `ck_resa_montant` la refuse |
| Réservation postérieure au départ | 72 | Rejet tracé | Règle RG13 |
| Trajet déjà en sur-réservation | 23 | Conservé, signalé | Données historiques valides au sens du sujet ; seules les nouvelles ventes sont refusées |
| Réservation antérieure à l'inscription du passager | 107 | Conservée, signalée | Valide au sens du sujet |

## 3. Schéma entité-association

```mermaid
erDiagram
    AGENCE |o--o{ AGENCE : "dépend de"
    AGENCE ||--o{ PASSAGER : "rattache"
    AGENCE ||--o{ TRAJET : "propose"
    CATEGORIE ||--o{ TRAJET : "classe"
    PASSAGER ||--o{ RESERVATION : "passe"
    TRAJET ||--o{ RESERVATION : "concerne"
    PASSAGER ||--o{ GROUPE_RESERVATION : "commande"
    GROUPE_RESERVATION |o--|{ RESERVATION : "regroupe"

    AGENCE {
        int id_agence PK
        string nom
        string ville
        string role
    }
    CATEGORIE {
        string code_categorie PK
    }
    PASSAGER {
        int id_passager PK
        string nom
        string prenom
        string email
        string telephone
        date date_inscription
    }
    TRAJET {
        int id_trajet PK
        string libelle
        datetime debut
        int duree_minutes
        int capacite
        decimal prix_unitaire
    }
    RESERVATION {
        int id_reservation PK
        datetime date_reservation
        int nb_places
        decimal montant
        string statut
    }
    GROUPE_RESERVATION {
        string id_groupe PK
    }
```

Le diagramme ci-dessus montre la forme finale des entités. Au niveau conceptuel, il se lit ainsi :

- **Association porteuse.** RESERVER relie PASSAGER (0,n) et TRAJET (0,n). Elle porte la date, le nombre de places, le montant et le statut. Comme un même couple (passager, trajet) peut se répéter (RG09), l'association reçoit son propre identifiant `id_reservation` et devient l'entité RESERVATION.
- **Association réflexive.** DEPENDRE relie AGENCE à elle-même : un site dépend de (1,1) un siège, et le siège a (0,n) sites (RG02).
- **Opération groupée.** Un GROUPE_RESERVATION est commandé par (1,1) passager. Il regroupe (2,n) réservations, toutes de ce passager (RG11, RG12). Une réservation appartient à (0,1) groupe.

Cardinalités vérifiées sur la base chargée :

- tout passager a au moins une réservation ;
- chaque groupe compte de 2 à 4 réservations valides.

Le modèle garde tout de même la cardinalité minimale 0 côté PASSAGER, car un nouvel inscrit n'a encore rien réservé.

## 4. Schéma relationnel

Notation : clé primaire **en gras**, clé étrangère précédée de `#`.

- **AGENCE** (**id_agence**, nom, ville, role, #id_agence_mere)
- **CATEGORIE** (**code_categorie**)
- **PASSAGER** (**id_passager**, nom, prenom, email, telephone, #id_agence, date_inscription)
- **PASSAGER_ALIAS** (**id_passager_source**, #id_passager, email_source)
- **TRAJET** (**id_trajet**, libelle, #code_categorie, #id_agence, debut, duree_minutes, capacite, prix_unitaire, places_confirmees)
- **GROUPE_RESERVATION** (**id_groupe**, #id_passager)
- **RESERVATION** (**id_reservation**, #id_passager, #id_trajet, date_reservation, nb_places, montant, statut, #id_groupe)
  - la clé étrangère `(id_groupe, id_passager)` référence `GROUPE_RESERVATION (id_groupe, id_passager)`

Tables de traçabilité, sans clé étrangère, car elles gardent des lignes que les contraintes refusent :

- **RESERVATION_REJETEE** (**id_reservation**, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe, motif, date_rejet)
- **ANOMALIE_DONNEE** (**type_anomalie, id_objet**, detail)

Choix à justifier dans le rapport :

| Choix | Raison |
|---|---|
| La ville du passager n'est pas stockée | Elle est toujours celle de son site de rattachement (0 exception sur 20 330 lignes) : elle se retrouve par jointure avec AGENCE. Ce choix est démontré en L3. |
| `TRAJET.places_confirmees` | Dénormalisation assumée (L3) : le contrôle de capacité lit une ligne au lieu de sommer les réservations. Le compteur est tenu par trigger (L4) ; 0 écart mesuré avec la somme des réservations. |
| Clé étrangère composée `fk_resa_groupe` | Elle garantit RG11 par une contrainte, sans trigger. |
| `id_agence <> 1` sur PASSAGER et TRAJET | Le siège ne propose pas de trajets et n'a pas de passagers (RG03, RG06). |

## 5. Contraintes nommées

62 contraintes, toutes nommées selon le préfixe de leur type :

| Préfixe | Type |
|---|---|
| `pk_` | clé primaire |
| `fk_` | clé étrangère |
| `uq_` | unicité |
| `ck_` | vérification |
| `nn_` | non nul |

Répartition par table :

| Table | Contraintes |
|---|---|
| AGENCE | 8 |
| CATEGORIE | 1 |
| PASSAGER | 10 |
| PASSAGER_ALIAS | 3 |
| TRAJET | 16 |
| GROUPE_RESERVATION | 4 |
| RESERVATION | 13 |
| RESERVATION_REJETEE | 4 |
| ANOMALIE_DONNEE | 3 |
| **Total** | **62** |

Le décompte par table et par type (`C` vérification et non nul, `P` clé primaire, `R` clé étrangère, `U` unicité) est affiché à la fin de [`resultats/01_modele.txt`](../resultats/01_modele.txt).

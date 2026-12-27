# Plateforme de données · groupe 02 · covoiturage (Rennes, Bordeaux, Grenoble)

Projet du cours *Data Storage Systems (SQL & NoSQL)*, EFREI.
Membres : Tristan Mendes Voufo Nguefack, Nizar Nouidir, Riham Kontar, Hajji Wajdi.

## Prérequis

- Le kit du cours installé, avec son conteneur Oracle `oracle-bdd` démarré (Oracle Database 26ai Free).
- Docker, avec les images du kit `mongo:7`, `redis:8` et `neo4j:5.26-community` (étapes NoSQL).
- Python 3.10 ou plus. Aucune bibliothèque à installer.

Les données du groupe (`donnees/donnees_groupe_02.zip`) sont décompressées automatiquement au premier lancement.

## Exécution, dans l'ordre

```powershell
python executer.py
```

```powershell
python executer.py mongo redis neo4j
```

La première commande lance les étapes Oracle 00 à 12 dans l'ordre. La seconde exporte d'Oracle les données
nettoyées, puis lance MongoDB, Redis et Neo4j, chacun dans ses propres conteneurs, recréés à chaque lancement.
Chaque étape écrit sa sortie complète dans `resultats/` et s'arrête à la première erreur.

- Une étape seule : `python executer.py 03`.
- Un autre conteneur Oracle que `oracle-bdd` : `python executer.py --conteneur NOM`.

| Étape | Script | Livrable |
|---|---|---|
| 00 | `sql/00_comptes.sql` (SYS) | comptes, rôles, répertoire des CSV |
| 01 | `sql/01_modele.sql` | L1 · tables et 62 contraintes nommées |
| 02 | `sql/02_chargement.sql` | L2 · chargement des CSV et traitement des défauts |
| 03 | `sql/03_controles.sql` | L2 · valeurs de contrôle C1 à C9 |
| 04 | `sql/04_requetes.sql` | L2 · 10 requêtes métier |
| 05 | `sql/05_normalisation.sql` | L3 · fichier à plat, dépendances mesurées, gain du compteur |
| 06 | `sql/06_fiabilite.sql` | L4 · triggers d'audit et de règles, package de l'opération groupée |
| 07 | `sql/07_concurrence.sql` | L4 · anomalie de concurrence à deux sessions, puis corrigée |
| 08 | `sql/08_performance.sql` | L5 · 3 requêtes lentes, plans et blocs lus, vue matérialisée |
| 09 | `sql/09_securite.sql` | L5 · rôles, vues de restriction, sécurité par ligne, audit unifié |
| 10 | `sql/10_distribution.sql` | L6 · fragments par site, liens, vues globales |
| 11 | `sql/11_panne_site.sql` | L6 · panne de Grenoble, mode dégradé, reprise |
| 12 | `sql/12_objet_bonus.sql` | bonus · type objet, héritage, méthode redéfinie |
| mongo | `nosql/mongo/*.js` | L6 · collection shardée, clé justifiée, panne d'un shard |
| redis | `nosql/redis/bloquer.lua` | L7 · blocage des places au pic |
| neo4j | `nosql/neo4j/*` | L7 · recommandation, comparée à la même requête dans Oracle |

Contrôles complémentaires du L7 : `python nosql/verifier_l7.py` (recalcul sur le ZIP, sans Docker) et
`python nosql/test_concurrence_redis.py` (16 clients Redis pour une place).

Le fichier à plat du L3 se régénère par `python 03_normalisation.py` (58 Mo, non versionné).

## Documents

- `rapport/Rapport_projet_groupe02.docx` : le rapport (12 pages et annexes).
- `docs/01_modele.md`, `docs/03_normalisation.md`, `docs/05_performance_securite.md`, `docs/06_distribution.md`,
  `docs/07_nosql.md` : le détail de chaque livrable.
- `docs/journal_de_bord.md` : le journal de bord, une section par membre.

## Valeurs de contrôle (`resultats/03_controles.txt`)

| | Valeur |
|---|---|
| C1 | 20 270 personnes |
| C2 | 304 opérations non valides : 152 trajets inexistants, 80 montants négatifs, 72 dates après le départ |
| C3 | 253 941 opérations valides confirmées |
| C4 | 08/07/2026 : 11 983 opérations |
| C5 | Rennes 2 473 852 · Bordeaux 3 498 647 · Grenoble 1 746 325 |
| C6 | 10 434 personnes sur au moins deux sites |
| C7 | 23 trajets en sur-réservation |
| C8 | 1 890 opérations groupées sur au moins deux sites |
| C9 | domicile-travail 77 428 · vacances 77 579 · week-end 76 762 · événement 76 879 |

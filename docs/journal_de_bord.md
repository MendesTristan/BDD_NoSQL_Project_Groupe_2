# Journal de bord · groupe 02 (plateforme de covoiturage)

Ce journal trace, au fil du projet, les décisions prises, les impasses, les erreurs rencontrées (avec le message
exact) et leur résolution. **Chaque membre tient sa propre section** : il y ajoute ses entrées datées et les pousse
lui-même (une branche, puis une pull request). On n'écrit jamais dans la section d'un autre.

## Les directives du projet

Sujet : « Plateforme de données », groupe 02, plateforme de covoiturage (siège à Paris, sites de Rennes, Bordeaux et
Grenoble). Données fournies : `donnees_groupe_02.zip` (agences, passagers, trajets, réservations).

| Livrable | Ce qui est demandé |
|---|---|
| L1 · Modèle | au moins 12 règles de gestion ; schéma entité-association avec une association porteuse ou ternaire et une association réflexive ou un héritage ; schéma relationnel ; script de création avec contraintes nommées |
| L2 · Chargement et requêtes | chargement des CSV avec traitement des défauts ; valeurs de contrôle C1 à C9 ; 10 requêtes métier avec énoncé et résultat (au moins une jointure externe, un HAVING, une sous-requête corrélée, une division, une fonction de fenêtrage) |
| L3 · Normalisation | fichier des opérations « à plat », dépendances fonctionnelles, décomposition en 3NF ou BCNF, dénormalisation assumée et justifiée |
| L4 · Fiabilité | deux triggers dont un journal d'audit ; un package pour l'opération groupée multi-sites, tout ou rien, qui refuse la sur-réservation ; une anomalie de concurrence reproduite avec deux sessions puis corrigée |
| L5 · Performance et sécurité | trois requêtes lentes avec plan et blocs lus avant et après ; une vue matérialisée ou un partitionnement ; rôles et vues de restriction ; sécurité par ligne, masquage ou audit unifié, avec la preuve de ce que voit chaque compte |
| L6 · Distribution | fragmentation par site (schémas, liens, vues globales) ; panne de site et reprise ; collection MongoDB shardée avec une clé justifiée par la répartition mesurée ; classement CAP / PACELC |
| L7 · NoSQL | au moins deux des cinq moteurs, chacun pour un besoin réel de la plateforme |
| L8 · ADR | deux ADR sur deux décisions prises |
| Bonus | un type objet avec héritage et une méthode, utilisés dans une requête |

Éléments obligatoires (un point chacun) : dépôt Git alimenté par chaque membre ; scripts qui tournent dans l'ordre,
sans erreur, sur un kit neuf ; ce journal de bord ; une déclaration d'usage de l'IA. Rapport de 12 pages au plus,
avec les valeurs C1 à C9 en tête et une capture d'écran par valeur de contrôle en annexe.

## Répartition du travail (d'après l'historique Git)

| Membre | Livrables |
|---|---|
| Tristan | mise en place du dépôt et du lanceur, L1, L2, preuves mesurées du L3, intégration et vérification de la chaîne complète, L7 (Redis, Neo4j), bonus objet |
| Nizar | correction de R01 et R04, L3 (fichier à plat et normalisation), L4 |
| Riham | L5, L6 |

## Tristan

**Mes principales décisions.**
- Une réservation a son propre identifiant, car un même couple passager-trajet se répète : RESERVER devient une
  association porteuse identifiée.
- Une opération invalide n'est jamais perdue : elle est rejetée avec son motif (`RESERVATION_REJETEE`).
- Une même personne n'a qu'une ligne : les adresses en double sont fusionnées, et les anciens identifiants gardés
  dans `PASSAGER_ALIAS`.
- Toutes les contraintes sont nommées, pour que chaque refus d'Oracle dise quelle règle est violée.
- Chaque chiffre du rapport vient d'une sortie produite par les scripts (`resultats/`), relancés sur une base neuve.
- Pour le L7, Redis et Neo4j suivent le modèle du cluster MongoDB de Riham : un conteneur recréé à chaque lancement.

| Date | Étape | Fait, erreur ou décision | Résolution |
|---|---|---|---|
| 21/12/2026 | mise en place | Installation du kit du cours et des données du groupe 02. Les essais se font sur un conteneur Oracle séparé (`covoit-oracle-test`, même image que le kit), pour ne pas abîmer la base du cours. | Le lanceur `executer.py` vise `oracle-bdd` (le kit) par défaut ; option `--conteneur` pour un autre conteneur. |
| 21/12/2026 | 00 comptes | Un commentaire placé après le `;` d'un `GRANT` fait échouer la ligne : `ORA-03405: End of query reached; no additional text should follow.` | Les commentaires sont mis sur leur propre ligne. |
| 21/12/2026 | 00 comptes | `GRANT EXECUTE ON sys.dbms_rls TO covoit` exécuté en SYSTEM : `ORA-01031: insufficient privileges` | L'étape 00 se connecte en `sys … as sysdba`. |
| 21/12/2026 | L1 modèle | Choix du modèle : AGENCE réflexive (un site dépend du siège), réservation avec son propre identifiant, car un même couple passager-trajet se répète 8 fois. 17 règles de gestion ; toutes les contraintes sont nommées. | `sql/01_modele.sql`, `docs/01_modele.md` |
| 21/12/2026 | 02 chargement | Défauts trouvés dans les CSV : 59 passagers sans adresse électronique, 60 adresses en double après passage en minuscules (fusionnées, C1 = 20 270), 152 trajets inexistants, 80 montants négatifs, 72 réservations après le départ (C2 = 304), 23 trajets déjà sur-réservés. | Selon le défaut : contrainte qui refuse, rejet tracé avec son motif (`RESERVATION_REJETEE`) ou anomalie signalée (`ANOMALIE_DONNEE`). Aucune ligne perdue. |
| 21/12/2026 | 03 contrôles | C1 écrit avec un `COUNT(*)` et une sous-requête scalaire dans le même `SELECT` : `ORA-00937: not a single-group group function` | Deux requêtes séparées. |
| 21/12/2026 | 03 contrôles | C1 à C9 recalculés à part, en Python, directement sur les CSV. | Valeurs identiques à celles d'Oracle. |
| 21/12/2026 | 04 requêtes | R04 (division) sur les 12 combinaisons site × catégorie : 0 passager, la question n'apporte rien. | Division par les 3 sites : 2 846 passagers (14 %). |
| 21/12/2026 | 04 requêtes | R03 au seuil de 1,8 fois le prix moyen du site : trop peu de lignes pour être parlant. | Seuil ramené à 1,7. |
| 21/12/2026 | Git | `git add` sous Windows : `warning: LF will be replaced by CRLF` (`core.autocrlf=true`) | `.gitattributes` avec `* text=auto eol=lf`, puis `git add --renormalize .` |
| 22/12/2026 | L1 et L2 | Réexécution complète des étapes 00 à 04 sur une base neuve. | C1 à C9 inchangés ; sorties régénérées et commitées. |
| 22/12/2026 | L1 schéma | Le schéma entité-association était un diagramme Mermaid : il ne suit pas la notation du cours M1-1 (associations en ovales, cardinalités) et ne s'affiche pas dans un rapport Word ou PDF. En le redessinant, j'ai vu que la cardinalité de DEPENDRE était fausse : un site dépend de 1,1 agence, mais le siège ne dépend de personne. | Schéma redessiné (`docs/L1_schema_EA.drawio`, export PNG). RESERVER est l'association porteuse et DEPENDRE la réflexive ; la cardinalité est corrigée en 0,1. |
| 22/12/2026 | Git | Le message du dernier commit était à corriger alors que d'autres fichiers étaient déjà indexés : un simple `git commit --amend` les aurait ajoutés au commit. | `git commit --amend --only -m "…"`, puis `git push --force-with-lease`. |
| 24/12/2026 | L2 | Nizar corrige R01 (le siège n'apparaît plus) et la question de R04 (pull request #1). La sortie enregistrée n'avait pas été régénérée. | Étape 04 relancée et sortie commitée. |
| 24/12/2026 | L2 | `python executer.py 04` : `ECHEC docker exec -u root... Error response from daemon: No such container: oracle-bdd` | Sur mon poste, la base est dans `covoit-oracle-test` : `python executer.py --conteneur covoit-oracle-test 04`. |
| 24/12/2026 | données | `git status` affiche ` D donnees/donnees_groupe_02.zip` : l'archive avait disparu du dossier, sans doute à cause de la synchronisation OneDrive. | `git restore donnees/donnees_groupe_02.zip` |
| 24/12/2026 | L3 | Relecture de la branche `l3_normalisation` de Nizar (script du fichier à plat et document). J'ai relancé son script : il retrouve 20 270 personnes, 275 494 réservations valides, 304 rejets et 23 trajets en sur-réservation. Son document présentait RESERVATION comme une table en 3NF, alors que `id_groupe → id_passager` y est transitive. | Branche fusionnée dans `main`. Le texte est corrigé : c'est une seconde dénormalisation assumée, contrôlée par la clé étrangère composée. |
| 24/12/2026 | L3 | Il fallait des preuves chiffrées. Les dépendances sont testées sur les données (étape Oracle 05) : 0 violation pour les vraies dépendances, 8 pour `id_groupe → id_passager` avant la fusion des doublons. Le fichier à plat occupe 72 Mo, contre 43,3 Mo une fois décomposé. La reconstruction redonne 275 494 lignes sur 275 494. | Section « Preuves mesurées » ajoutée à `docs/03_normalisation.md`. |
| 24/12/2026 | L3 | Mesure du gain du compteur `places_confirmees` en blocs lus : 3 blocs avec le compteur, contre 1 729 sans index (7 avec un index dédié). Pour la recherche de places libres : 3 blocs contre 1 780. | Le compteur est gardé. Le document signale qu'un index dédié suffirait pour un trajet isolé, mais pas pour la recherche. |
| 24/12/2026 | L3 | Le CSV à plat fait 58 Mo et n'est pas versionné. | Le document donne la commande qui le régénère et un extrait de 4 lignes (`docs/L3_extrait_operations_a_plat.csv`). |
| 26/12/2026 | Git | Nizar (L4) et Riham (L5, L6) ont poussé leurs livrables par pull request. Mes propres versions de L4 à L6, jamais commitées, entraient en conflit avec les leurs : `git pull` aurait mélangé les deux. | Travail local commité dans une branche de sauvegarde, `main` remis au niveau de GitHub, puis comparaison livrable par livrable : la version de l'équipe est complète, je la garde. |
| 26/12/2026 | vérification | Chaîne Oracle de l'équipe relancée en entier (00 à 12) : tout passe. Mais `executer.py` appelle une étape 12 dont le script, `sql/12_objet_bonus.sql`, n'a jamais été poussé. Elle ne passait chez moi que grâce à une ancienne copie restée dans le conteneur Oracle. Sur un kit neuf, elle aurait échoué. | Script du bonus objet ajouté au dépôt. |
| 26/12/2026 | L3 | Après la relance complète, la sortie du L3 ne correspond plus au document : 3 blocs contre 3 avec un index dédié pour un trajet, et 3 351 contre 5 061 blocs pour la recherche (au lieu de 3 contre 1 780). Mes premiers chiffres avaient été pris sur une base où l'index de mon ancien L5 existait déjà. | Document aligné sur un enchaînement complet. Pour un trajet seul, le compteur n'apporte rien face à un index ; son intérêt est la recherche de places libres (Q2 du L5 : 44 blocs) et le verrouillage d'une seule ligne. |
| 26/12/2026 | L7 | Redis et Neo4j ajoutés au lanceur de l'équipe, chacun dans un conteneur recréé à chaque lancement, comme leur cluster MongoDB. | Redis : 500 demandes pour 90 places, 90 acceptées, 0 sur-réservation. Neo4j : mêmes 5 trajets que la requête SQL dans Oracle. |
| 26/12/2026 | L7 Redis | En relisant `bloquer.lua`, je doute de `PEXPIRE KEYS[2] ARGV[3]` : la clé des blocages prend la durée du *dernier* blocage posé. Essai sur un trajet à 2 places : A bloque pour 10 min (réponse 1), B bloque pour 1 s (réponse 0). 1,5 s plus tard, `ZCARD` vaut 0 : les deux blocages ont disparu. C obtient une place (1), D aussi (0), alors que A croit toujours tenir la sienne. | La clé vit jusqu'à la fin du blocage qui finit le plus tard (plus grand score de l'ensemble trié). Même essai : C prend la place de B (0), D est refusé (-1), A garde la sienne. L'essai est ajouté à la sortie (section 3 bis) et l'étape échoue s'il ne passe pas. |
| 26/12/2026 | L7 Neo4j | La recommandation du passager 4822 donne 5 trajets qui ont tous un score de 1 : leur ordre ne vient que du numéro de trajet. Mesure dans Oracle : 1,2 passager par trajet en moyenne, et seulement 28 couples de passagers ont voyagé ensemble au moins deux fois. Nos données contiennent très peu de liens entre passagers. | Ajout d'un deuxième critère, l'affinité : le nombre de ses trajets passés de même site et de même catégorie. |
| 26/12/2026 | L7 Neo4j | Impasse : en listant les 30 premiers candidats, 18 ont la même affinité, 8 (son historique compte 8 trajets Grenoble vacances et 8 Grenoble week-end). L'ordre retombait encore sur le numéro de trajet. | Troisième critère : le départ le plus proche. Résultat : 169222, 31839, 24042, 231476, 178249, tous Grenoble vacances ou week-end ; le trajet Rennes événement sort du classement. Neo4j et Oracle rendent les mêmes 5 trajets dans le même ordre. |
| 26/12/2026 | L7 Neo4j | La comparaison avec Oracle était faite sans index sur `reservation.id_trajet`. | Mesure refaite avec un index `(id_trajet, statut, id_passager)` : 3 580 → 1 948 blocs lus, mais le temps ne bouge pas (0,12 s contre 0,14 s, les blocs sont déjà en mémoire). L'écart avec Neo4j (65 ms) vient des trois auto-jointures, pas de l'index. L'index de test est supprimé après la mesure. |

## Nizar

| Date | Étape | Fait, erreur ou décision | Résolution |
|---|---|---|---|

## Riham

| Date | Étape | Fait, erreur ou décision | Résolution |
|---|---|---|---|

## Hajji Wajdi

| Date | Étape | Fait, erreur ou décision | Résolution |
|---|---|---|---|
| 27/12/2026 | L7 Docker | ORA-00600: internal error code, arguments: [ksipc: no private ips avail for use], [], [], [], [], [], [], [], [], [], [], [] | Le conteneur Oracle lancé avec --network none ne démarre pas. Après création d’un réseau Docker interne sans port publié, Oracle démarre et 00_comptes passe. |
| 27/12/2026 | L7 Redis | La série de 500 demandes provient d’un seul client. | Test complémentaire sur la dernière place avec 16 clients redis-cli. Une acceptation, 15 refus et un seul blocage actif. |
| 27/12/2026 | L7 | Le filtre du 8 juillet ne porte que sur les candidats. Six des 31 trajets du passager 4822 sont à venir. | Recalcul sur le ZIP avec nosql/verifier_l7.py. Les trois sorties concordent. Avec 25 départs passés, deux propositions changent. |
| 27/12/2026 | L8 | Comment justifier un second moteur alors que le pic observé atteint 19 opérations en une minute ? | ADR-01 distingue option et vente. ADR-02 compare Neo4j aux deux plans Oracle et fixe les conditions de réexamen. |

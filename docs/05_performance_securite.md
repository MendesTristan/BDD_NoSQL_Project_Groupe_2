# L5 · Performance et sécurité

Scripts : [`sql/08_performance.sql`](../sql/08_performance.sql) et [`sql/09_securite.sql`](../sql/09_securite.sql), lancés par `python executer.py 08 09` après les étapes 00 à 07.
Sorties : [`resultats/08_performance.txt`](../resultats/08_performance.txt) et [`resultats/09_securite.txt`](../resultats/09_securite.txt).
Base : Oracle AI Database 26ai Free (23.26), RESERVATION 275 494 lignes sur 1 756 blocs, TRAJET 342 857 lignes sur 3 394 blocs, PASSAGER 20 270 lignes.

## 1. Trois requêtes lentes

Les trois requêtes viennent de l'usage de la plateforme pendant le pic « départs en vacances ». Avant L5, le schéma n'a aucun index secondaire : seules les clés primaires et uniques sont indexées.

| N° | Besoin | Fréquence |
|---|---|---|
| Q1 | Page « Mes réservations » : l'historique du passager 4822, celui qui a le plus de réservations (34, sur trois sites) | à chaque connexion d'un passager |
| Q2 | Recherche : trajets « vacances » de Bordeaux le 13/08/2026 avec au moins une place libre, les 20 premiers. Le 13/08 est le jour qui compte le plus de départs vacances de Bordeaux (79 trajets) | à chaque recherche, très forte pendant le pic |
| Q3 | Tableau de bord du siège : réservations, places et chiffre d'affaires confirmés par site, en juillet et août 2026 | plusieurs fois par jour |

### Mesure

Chaque requête est exécutée deux fois ; seule la seconde est mesurée (plan déjà calculé, blocs en cache), comme pour la mesure du compteur en L3. Deux mesures concordantes sont relevées :
- `session logical reads` (V$MYSTAT) avant et après l'exécution : les blocs lus par la requête entière ;
- le plan réel `DBMS_XPLAN.DISPLAY_CURSOR(..., 'ALLSTATS LAST')`, obtenu grâce à l'indication `gather_plan_statistics` : la colonne *Buffers* donne les blocs lus par chaque opération.

Le texte des requêtes est écrit une seule fois (table PERF_REQUETE) ; un marqueur `/* L5_Qn_AVANT */` ou `/* L5_Qn_APRES */` permet de retrouver chaque plan. Le nombre de lignes renvoyées est identique avant et après (34, 20 et 6).

### Résultats

| N° | Plan avant | Blocs avant | Optimisation | Plan après | Blocs après | Gain |
|---|---|---:|---|---|---:|---:|
| Q1 | `TABLE ACCESS FULL RESERVATION` (1 719 blocs pour 34 lignes) | 1 795 | index `IX_RESA_PASSAGER (id_passager)` | `INDEX RANGE SCAN IX_RESA_PASSAGER` (3 blocs) puis accès par ROWID | 110 | × 16 |
| Q2 | `TABLE ACCESS FULL TRAJET` (3 359 blocs pour 20 lignes) | 3 369 | index composé `IX_TRAJET_RECHERCHE (id_agence, code_categorie, debut)` | `INDEX RANGE SCAN IX_TRAJET_RECHERCHE` (22 blocs) | 44 | × 77 |
| Q3 | deux `TABLE ACCESS FULL` et deux `HASH JOIN` (21 706 réservations agrégées) | 5 092 | vue matérialisée `MV_ACTIVITE_MOIS` avec réécriture de requête | `MAT_VIEW REWRITE ACCESS FULL MV_ACTIVITE_MOIS` | 2 | × 2 546 |

### Justification des choix

**Q1 · index sur la clé étrangère.** RESERVATION.id_passager est une clé étrangère sans index : chaque historique lit toute la table. L'index rend aussi service aux verrous : sans lui, supprimer ou fusionner un passager (RG04, droit à l'effacement) verrouille toute la table RESERVATION le temps de la vérification. Les 110 blocs restants : 34 lectures de RESERVATION, 70 de TRAJET par sa clé (index et table, une par réservation) et 6 d'AGENCE ; ils croissent avec le nombre de réservations du passager, pas avec la taille de la table.

**Q2 · ordre des colonnes de l'index.** Les deux égalités (site, catégorie) viennent avant l'intervalle sur `debut` : l'index lit alors une seule plage contiguë, celle du jour cherché. Dans l'ordre inverse, la plage du jour contiendrait les trajets de tous les sites et de toutes les catégories. Le critère « une place libre » (`capacite - places_confirmees >= 1`) reste un filtre sur la table : c'est le compteur dénormalisé de L3 qui évite ici une jointure sur les réservations.

**Q3 · vue matérialisée plutôt que partitionnement.** La vue agrège RESERVATION × TRAJET × AGENCE par site, mois et statut : 144 lignes au lieu de 275 494. La requête du tableau de bord n'est pas modifiée : l'optimiseur la réécrit lui-même sur la vue (`ENABLE QUERY REWRITE`). Un partitionnement de TRAJET par mois aurait réduit la lecture de TRAJET aux deux mois d'été, mais il aurait laissé la jointure et l'agrégation de 21 706 réservations à chaque affichage.

**Rafraîchissement à la demande.** La vue est en `REFRESH COMPLETE ON DEMAND`, rafraîchie chaque nuit ; le rafraîchissement complet mesuré prend 0,7 s. Un rafraîchissement `ON COMMIT` aurait ajouté du travail et un verrou sur la vue à chaque réservation, précisément pendant le pic. Le risque d'un chiffre périmé est écarté par `QUERY_REWRITE_INTEGRITY = ENFORCED` (valeur par défaut, vérifiée) : dès qu'une réservation est validée, la vue devient périmée, l'optimiseur cesse de l'utiliser et la requête retombe sur les tables, plus lente mais exacte.

**Coût des index.** Chaque index ajoute une écriture à chaque réservation (IX_RESA_PASSAGER) ou à chaque création de trajet (IX_TRAJET_RECHERCHE). Le rapport lectures/écritures de la plateforme (recherches et consultations bien plus nombreuses que les réservations) justifie ce coût ; l'index sur RESERVATION.id_trajet n'a pas été créé, car le contrôle de capacité passe par le compteur de TRAJET (L3, L4).

## 2. Sécurité

### Comptes et rôles

Les comptes sont créés par [`sql/00_comptes.sql`](../sql/00_comptes.sql) ; 09 donne les droits et pose les mécanismes.

| Compte | Rôle | Reçoit | Usage |
|---|---|---|---|
| COVOIT | propriétaire | toutes les tables | siège, administration |
| COVOIT_AGENT_RENNES, COVOIT_AGENT_GRENOBLE | COVOIT_ROLE_AGENT | `SELECT` sur la vue V_RESERVATION_AGENT seulement | accueil d'un site : retrouver la réservation d'un passager |
| COVOIT_ANALYSTE | COVOIT_ROLE_ANALYSTE | `SELECT` sur la vue V_ACTIVITE_SITE seulement | pilotage : chiffres agrégés |

Aucun rôle ne reçoit de droit sur une table : chaque compte applicatif ne passe que par une vue.

### Vues de restriction (minimisation)

- **V_RESERVATION_AGENT** : réservation, trajet, site et nom et prénom du passager. Elle exclut le courriel, le téléphone et la date d'inscription, dont l'agent n'a pas besoin pour retrouver une réservation au guichet.
- **V_ACTIVITE_SITE** : nombres de réservations, places et montants par site, mois, catégorie et statut. Elle ne contient aucun identifiant de passager.

### Sécurité par ligne (VPD)

La politique `POL_SITE_AGENT` (DBMS_RLS, sur V_RESERVATION_AGENT, en lecture) appelle la fonction `FN_RLS_SITE`, qui ajoute à chaque requête le prédicat `id_agence = <site de l'agent>`. Le site est lu dans le nom du compte (COVOIT_AGENT_RENNES → Rennes) ; le site d'une réservation est celui de son trajet (RG15). Le propriétaire voit tout ; tout autre compte reçoit `1 = 0` et ne voit rien.

### Audit unifié

La politique `AUD_LECTURE_PASSAGER` trace toute lecture de PASSAGER et de V_RESERVATION_AGENT par les trois comptes applicatifs, qu'elle réussisse ou non.

### Preuve de ce que voit chaque compte

| Compte | Voit | Ne voit pas (erreur obtenue) |
|---|---|---|
| COVOIT | 275 494 réservations : Bordeaux 125 351, Grenoble 61 983, Rennes 88 160 ; 34 réservations du passager 4822 sur 3 sites | |
| COVOIT_AGENT_RENNES | 88 160 réservations, toutes de Rennes ; 3 des 34 réservations du passager 4822 | le courriel (`ORA-00904: "EMAIL": invalid identifier`) ; la table PASSAGER et la vue de l'analyste (`ORA-00942`) |
| COVOIT_AGENT_GRENOBLE | 61 983 réservations, toutes de Grenoble ; 29 réservations du passager 4822 | une réservation de Rennes désignée par son identifiant (0 ligne) ; modification refusée (`ORA-41900: missing UPDATE privilege`) |
| COVOIT_ANALYSTE | activité agrégée, par exemple 1 149 réservations vacances confirmées à Bordeaux en juillet 2026 | les réservations nominatives et la table PASSAGER (`ORA-00942`) |

Trace d'audit de la démonstration, relue sous COVOIT dans UNIFIED_AUDIT_TRAIL : les lectures réussies (code retour 0) et les tentatives refusées (code 2004, violation de privilège) de chaque compte. Une lecture de la vue V_RESERVATION_AGENT est aussi tracée sur PASSAGER, l'objet qu'elle lit.

### Points d'attention

- Oracle 23ai écrit la trace d'audit immédiatement : la procédure `DBMS_AUDIT_MGMT.FLUSH_UNIFIED_AUDIT_TRAIL` des versions précédentes n'existe plus (`PLS-00302`).
- Une politique d'audit activée `BY <compte>` ne se désactive pas par un simple `NOAUDIT POLICY` (`ORA-46361` au `DROP AUDIT POLICY`) : 00 et 09 la désactivent compte par compte.
- `COVOIT` reçoit `QUERY REWRITE` (vue matérialisée) et `AUDIT_ADMIN` (politique d'audit et lecture de la trace) dans 00.

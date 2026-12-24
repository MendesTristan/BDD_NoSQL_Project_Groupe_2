-- 05 · L3 : fichier « à plat », dépendances fonctionnelles et décomposition.  Compte COVOIT.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

BEGIN EXECUTE IMMEDIATE 'DROP TABLE operation_a_plat PURGE'; EXCEPTION WHEN OTHERS THEN NULL; END;
/
-- Le fichier à plat est reconstruit depuis les CSV, sans fusion des doublons ; opérations valides seulement
CREATE TABLE operation_a_plat AS
SELECT e.id_reservation, e.date_reservation, TO_NUMBER(e.nb_places) AS nb_places, r.montant, e.statut, e.id_groupe,
       e.id_passager, p.nom, p.prenom, p.email, p.telephone, p.ville AS ville_passager, p.id_agence AS agence_passager,
       p.date_inscription, e.id_trajet, t.libelle, t.categorie, t.id_agence AS agence_trajet, a.nom AS nom_agence,
       a.ville AS ville_agence, t.debut, t.duree_minutes, t.capacite, t.prix_unitaire, r.id_passager AS id_passager_fusionne
FROM ext_reservations e
JOIN reservation r    ON r.id_reservation = TO_NUMBER(e.id_reservation)
JOIN ext_passagers p  ON p.id_passager = e.id_passager
JOIN ext_trajets t    ON t.id_trajet = e.id_trajet
JOIN ext_agences a    ON a.id_agence = t.id_agence;

PROMPT == Dépendances fonctionnelles testées sur les données (0 violation = la dépendance tient)
SET SERVEROUTPUT ON
DECLARE
  PROCEDURE tester(p_gauche VARCHAR2, p_droite VARCHAR2) IS
    v NUMBER;
  BEGIN
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM (SELECT ' || p_gauche || ' FROM operation_a_plat WHERE '
      || REPLACE(p_gauche, ',', ' IS NOT NULL AND ') || ' IS NOT NULL GROUP BY ' || p_gauche
      || ' HAVING COUNT(DISTINCT ' || REPLACE(p_droite, ',', '||''|''||') || ') > 1)' INTO v;
    DBMS_OUTPUT.PUT_LINE(RPAD(p_gauche, 26) || ' -> ' || RPAD(p_droite, 72) || LPAD(v, 7) || ' violation(s)');
  END;
BEGIN
  tester('id_reservation', 'id_passager,id_trajet,date_reservation,nb_places,montant,statut,id_groupe');
  tester('id_passager',    'nom,prenom,email,telephone,ville_passager,agence_passager,date_inscription');
  tester('id_trajet',      'libelle,categorie,agence_trajet,debut,duree_minutes,capacite,prix_unitaire');
  tester('agence_trajet',  'nom_agence,ville_agence');
  tester('ville_passager', 'agence_passager');
  tester('agence_passager', 'ville_passager');
  tester('id_trajet,nb_places', 'montant');
  tester('id_groupe',      'id_passager');
  tester('id_groupe',      'id_passager_fusionne');
  tester('id_groupe',      'date_reservation');
  tester('nom,prenom',     'id_passager');
  tester('id_passager,id_trajet', 'id_reservation');
END;
/

PROMPT == Coût de la redondance : même contenu, à plat puis décomposé (données seules, hors index)
SELECT CASE WHEN segment_name = 'OPERATION_A_PLAT' THEN 'à plat' ELSE 'décomposé' END AS forme,
       COUNT(*) AS tables, ROUND(SUM(bytes) / 1048576, 1) AS mo
FROM user_segments WHERE segment_name IN ('OPERATION_A_PLAT', 'RESERVATION', 'PASSAGER', 'GROUPE_RESERVATION', 'AGENCE', 'CATEGORIE', 'TRAJET')
GROUP BY CASE WHEN segment_name = 'OPERATION_A_PLAT' THEN 'à plat' ELSE 'décomposé' END;

PROMPT == Décomposition sans perte : la jointure des relations redonne exactement le fichier à plat
SELECT COUNT(*) AS lignes_a_plat,
       COUNT(CASE WHEN f.capacite = t.capacite AND f.prix_unitaire = t.prix_unitaire AND f.nom = p.nom
                   AND f.ville_passager = ap.ville AND f.ville_agence = at.ville AND f.nb_places = r.nb_places THEN 1 END) AS lignes_retrouvees
FROM operation_a_plat f
JOIN reservation r ON r.id_reservation = f.id_reservation
JOIN passager p ON p.id_passager = r.id_passager JOIN agence ap ON ap.id_agence = p.id_agence
JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence at ON at.id_agence = t.id_agence;

PROMPT == Dénormalisation assumée : le compteur TRAJET.PLACES_CONFIRMEES est égal à la somme des réservations
SELECT COUNT(*) AS trajets, COUNT(CASE WHEN t.places_confirmees <> NVL(r.n, 0) THEN 1 END) AS ecarts
FROM trajet t LEFT JOIN (SELECT id_trajet, SUM(nb_places) AS n FROM reservation WHERE statut = 'CONFIRMEE' GROUP BY id_trajet) r
  ON r.id_trajet = t.id_trajet;
PROMPT == Gain du compteur : blocs lus (session logical reads) pour connaître les places prises, avec et sans compteur
-- Chaque lecture est exécutée deux fois ; seule la seconde est mesurée (blocs déjà en cache, plan déjà calculé).
DECLARE
  v_trajet NUMBER;
  PROCEDURE mesurer(p_libelle VARCHAR2, p_sql VARCHAR2) IS
    v_avant NUMBER; v_apres NUMBER; v_res NUMBER;
    FUNCTION lus RETURN NUMBER IS v NUMBER;
    BEGIN
      SELECT m.value INTO v FROM v$mystat m JOIN v$statname n ON n.statistic# = m.statistic#
      WHERE n.name = 'session logical reads';
      RETURN v;
    END;
  BEGIN
    EXECUTE IMMEDIATE p_sql INTO v_res;
    v_avant := lus;
    EXECUTE IMMEDIATE p_sql INTO v_res;
    v_apres := lus;
    DBMS_OUTPUT.PUT_LINE(RPAD(p_libelle, 66) || ' résultat ' || LPAD(v_res, 5) || LPAD(v_apres - v_avant, 8) || ' blocs');
  END;
BEGIN
  FOR i IN (SELECT 1 FROM user_indexes WHERE index_name = 'IX_RESA_TRAJET_L3') LOOP
    EXECUTE IMMEDIATE 'DROP INDEX ix_resa_trajet_l3'; END LOOP;
  -- le trajet qui a le plus de réservations
  SELECT id_trajet INTO v_trajet FROM (SELECT id_trajet FROM reservation GROUP BY id_trajet ORDER BY COUNT(*) DESC, id_trajet)
  WHERE ROWNUM = 1;
  DBMS_OUTPUT.PUT_LINE('Contrôle de capacité d''un trajet (trajet ' || v_trajet || ')');
  mesurer('  avec le compteur : une ligne de TRAJET lue par sa clé',
          'SELECT places_confirmees FROM trajet WHERE id_trajet = ' || v_trajet);
  mesurer('  sans compteur : somme des réservations, sans index sur id_trajet',
          'SELECT NVL(SUM(nb_places), 0) FROM reservation WHERE statut = ''CONFIRMEE'' AND id_trajet = ' || v_trajet);
  EXECUTE IMMEDIATE 'CREATE INDEX ix_resa_trajet_l3 ON reservation (id_trajet, statut, nb_places)';
  mesurer('  sans compteur : somme des réservations, avec un index dédié',
          'SELECT NVL(SUM(nb_places), 0) FROM reservation WHERE statut = ''CONFIRMEE'' AND id_trajet = ' || v_trajet);
  EXECUTE IMMEDIATE 'DROP INDEX ix_resa_trajet_l3';
  DBMS_OUTPUT.PUT_LINE('Recherche : trajets « vacances » de Bordeaux partant le 11/07/2026 avec au moins une place libre');
  mesurer('  avec le compteur',
          'SELECT COUNT(*) FROM trajet WHERE id_agence = 3 AND code_categorie = ''vacances'' AND debut >= DATE ''2026-07-11'''
          || ' AND debut < DATE ''2026-07-12'' AND capacite - places_confirmees >= 1');
  mesurer('  sans compteur : jointure externe sur la somme des réservations',
          'SELECT COUNT(*) FROM trajet t LEFT JOIN (SELECT id_trajet, SUM(nb_places) AS n FROM reservation'
          || ' WHERE statut = ''CONFIRMEE'' GROUP BY id_trajet) r ON r.id_trajet = t.id_trajet'
          || ' WHERE t.id_agence = 3 AND t.code_categorie = ''vacances'' AND t.debut >= DATE ''2026-07-11'''
          || ' AND t.debut < DATE ''2026-07-12'' AND t.capacite - NVL(r.n, 0) >= 1');
END;
/
DROP TABLE operation_a_plat PURGE;
EXIT

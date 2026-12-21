-- 02 · L2 : chargement des CSV et traitement des défauts.  Compte COVOIT.
-- Les CSV sont lus par des tables externes : aucune ligne source n'est modifiée.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE ROLLBACK
SET TIMING ON

DECLARE
  PROCEDURE externe(p_table VARCHAR2, p_fichier VARCHAR2, p_colonnes VARCHAR2) IS
    v_cols VARCHAR2(4000);
  BEGIN
    BEGIN EXECUTE IMMEDIATE 'DROP TABLE ' || p_table; EXCEPTION WHEN OTHERS THEN NULL; END;
    v_cols := REPLACE(p_colonnes, ',', ' VARCHAR2(200 CHAR),') || ' VARCHAR2(200 CHAR)';
    EXECUTE IMMEDIATE 'CREATE TABLE ' || p_table || ' (' || v_cols || ')
      ORGANIZATION EXTERNAL (TYPE ORACLE_LOADER DEFAULT DIRECTORY covoit_donnees
        ACCESS PARAMETERS (RECORDS DELIMITED BY NEWLINE CHARACTERSET AL32UTF8 SKIP 1
          NOLOGFILE NOBADFILE NODISCARDFILE
          FIELDS TERMINATED BY '','' NOTRIM MISSING FIELD VALUES ARE NULL)
        LOCATION (''' || p_fichier || ''')) REJECT LIMIT 0';
  END;
BEGIN
  externe('ext_agences',      'agences.csv',      'id_agence,nom,ville,role');
  externe('ext_passagers',    'passagers.csv',    'id_passager,nom,prenom,email,telephone,ville,id_agence,date_inscription');
  externe('ext_trajets',      'trajets.csv',      'id_trajet,libelle,categorie,id_agence,debut,duree_minutes,capacite,prix_unitaire');
  externe('ext_reservations', 'reservations.csv', 'id_reservation,id_passager,id_trajet,date_reservation,nb_places,montant,statut,id_groupe');
END;
/

PROMPT == Lignes lues dans les fichiers
SELECT (SELECT COUNT(*) FROM ext_agences) agences, (SELECT COUNT(*) FROM ext_passagers) passagers,
       (SELECT COUNT(*) FROM ext_trajets) trajets, (SELECT COUNT(*) FROM ext_reservations) reservations FROM dual;

INSERT INTO agence (id_agence, nom, ville, role, id_agence_mere)
SELECT TO_NUMBER(id_agence), nom, ville, role, CASE role WHEN 'site' THEN 1 END FROM ext_agences;

INSERT INTO categorie SELECT DISTINCT categorie FROM ext_trajets;

PROMPT == Défaut 1 : doublons de personnes (casse, espaces) -> fusion sur le plus petit identifiant
INSERT ALL
  WHEN id_source = id_canonique THEN
    INTO passager (id_passager, nom, prenom, email, telephone, id_agence, date_inscription)
    VALUES (id_source, nom, prenom, email_norm, telephone, id_agence, date_inscription)
  WHEN id_source <> id_canonique THEN
    INTO passager_alias (id_passager_source, id_passager, email_source)
    VALUES (id_source, id_canonique, email)
SELECT s.*, MIN(id_source) OVER (PARTITION BY NVL(email_norm, 'sans-adresse-' || id_source)) AS id_canonique
FROM  (SELECT TO_NUMBER(id_passager) AS id_source, nom, prenom, email,
              LOWER(REGEXP_REPLACE(email, '[[:space:]]')) AS email_norm, telephone,
              TO_NUMBER(id_agence) AS id_agence, TO_DATE(date_inscription, 'YYYY-MM-DD') AS date_inscription
       FROM ext_passagers) s;

INSERT /*+ APPEND */ INTO trajet (id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire)
SELECT TO_NUMBER(id_trajet), libelle, categorie, TO_NUMBER(id_agence), TO_DATE(debut, 'YYYY-MM-DD HH24:MI:SS'),
       TO_NUMBER(duree_minutes), TO_NUMBER(capacite), TO_NUMBER(prix_unitaire, '99999D99', 'NLS_NUMERIC_CHARACTERS=''.,''')
FROM ext_trajets;
COMMIT;

-- Table de travail : types convertis, passager canonique, motif de rejet éventuel
CREATE TABLE tmp_reservation AS
SELECT r.*, CASE WHEN t.id_trajet IS NULL            THEN 'TRAJET_INEXISTANT'
                 WHEN r.montant < 0                  THEN 'MONTANT_NEGATIF'
                 WHEN r.date_reservation > t.debut   THEN 'DATE_APRES_DEPART' END AS motif
FROM  (SELECT TO_NUMBER(e.id_reservation) AS id_reservation,
              NVL(a.id_passager, TO_NUMBER(e.id_passager)) AS id_passager,
              TO_NUMBER(e.id_passager) AS id_passager_source,
              TO_NUMBER(e.id_trajet) AS id_trajet, TO_DATE(e.date_reservation, 'YYYY-MM-DD HH24:MI:SS') AS date_reservation,
              TO_NUMBER(e.nb_places) AS nb_places,
              TO_NUMBER(e.montant, '99999D99', 'NLS_NUMERIC_CHARACTERS=''.,''') AS montant, e.statut, e.id_groupe
       FROM ext_reservations e LEFT JOIN passager_alias a ON a.id_passager_source = TO_NUMBER(e.id_passager)) r
LEFT JOIN trajet t ON t.id_trajet = r.id_trajet;

PROMPT == Défaut 2 : opérations non valides -> rejet tracé avec son motif
INSERT INTO reservation_rejetee (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe, motif)
SELECT id_reservation, id_passager_source, id_trajet, date_reservation, nb_places, montant, statut, id_groupe, motif
FROM tmp_reservation WHERE motif IS NOT NULL;

INSERT INTO groupe_reservation (id_groupe, id_passager)
SELECT DISTINCT id_groupe, id_passager FROM tmp_reservation WHERE id_groupe IS NOT NULL;

INSERT /*+ APPEND */ INTO reservation (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe)
SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe
FROM tmp_reservation WHERE motif IS NULL;
COMMIT;

PROMPT == Compteur de places confirmées (dénormalisation)
MERGE INTO trajet t
USING (SELECT id_trajet, SUM(nb_places) AS n FROM reservation WHERE statut = 'CONFIRMEE' GROUP BY id_trajet) r
ON (t.id_trajet = r.id_trajet) WHEN MATCHED THEN UPDATE SET t.places_confirmees = r.n;

PROMPT == Défauts 3 à 6 : lignes conservées et signalées
INSERT INTO anomalie_donnee
SELECT 'SURRESERVATION_HISTORIQUE', id_trajet, places_confirmees || ' places confirmées pour ' || capacite
FROM trajet WHERE places_confirmees > capacite;
INSERT INTO anomalie_donnee
SELECT 'PASSAGER_SANS_EMAIL', id_passager, NULL FROM passager WHERE email IS NULL;
INSERT INTO anomalie_donnee
SELECT 'RESERVATION_AVANT_INSCRIPTION', r.id_reservation, 'réservé le ' || TO_CHAR(r.date_reservation, 'YYYY-MM-DD')
       || ', inscrit le ' || TO_CHAR(p.date_inscription, 'YYYY-MM-DD')
FROM reservation r JOIN passager p ON p.id_passager = r.id_passager
WHERE TRUNC(r.date_reservation) < p.date_inscription;
INSERT INTO anomalie_donnee
SELECT 'DOUBLE_RESERVATION_MEME_TRAJET', id_reservation, 'passager ' || id_passager || ', trajet ' || id_trajet
FROM (SELECT r.*, ROW_NUMBER() OVER (PARTITION BY id_passager, id_trajet ORDER BY id_reservation) rn
      FROM reservation r WHERE statut = 'CONFIRMEE') WHERE rn > 1;
COMMIT;

SET TIMING OFF
PROMPT == Contrôle : tout ce qui est lu est soit chargé, soit rejeté, soit fusionné
SELECT (SELECT COUNT(*) FROM passager) AS personnes, (SELECT COUNT(*) FROM passager_alias) AS fusionnes,
       (SELECT COUNT(*) FROM trajet) AS trajets, (SELECT COUNT(*) FROM reservation) AS valides,
       (SELECT COUNT(*) FROM reservation_rejetee) AS rejetees FROM dual;
SELECT type_anomalie, COUNT(*) AS nb FROM anomalie_donnee GROUP BY type_anomalie ORDER BY 1;

DECLARE
  v_src NUMBER; v_dst NUMBER;
BEGIN
  SELECT COUNT(*) INTO v_src FROM ext_reservations;
  SELECT (SELECT COUNT(*) FROM reservation) + (SELECT COUNT(*) FROM reservation_rejetee) INTO v_dst FROM dual;
  IF v_src <> v_dst THEN RAISE_APPLICATION_ERROR(-20001, 'Lignes perdues : ' || v_src || ' lues, ' || v_dst || ' chargées'); END IF;
END;
/

PROMPT == Preuve : les contraintes déclaratives refusent elles-mêmes deux des trois motifs
SET SERVEROUTPUT ON
BEGIN
  FOR r IN (SELECT motif, MIN(id_reservation) AS id FROM reservation_rejetee
            WHERE motif <> 'DATE_APRES_DEPART' GROUP BY motif ORDER BY motif) LOOP
    BEGIN
      INSERT INTO reservation (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut)
      SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut
      FROM reservation_rejetee WHERE id_reservation = r.id;
      RAISE_APPLICATION_ERROR(-20002, 'La ligne ' || r.id || ' aurait dû être refusée');
    EXCEPTION WHEN OTHERS THEN
      IF SQLCODE = -20002 THEN RAISE; END IF;
      DBMS_OUTPUT.PUT_LINE(r.motif || ' (réservation ' || r.id || ') -> ' || SUBSTR(SQLERRM, 1, 120));
    END;
  END LOOP;
  ROLLBACK;
END;
/
DROP TABLE tmp_reservation PURGE;

BEGIN DBMS_STATS.GATHER_SCHEMA_STATS(USER); END;
/
EXIT

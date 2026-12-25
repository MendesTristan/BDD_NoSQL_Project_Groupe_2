-- 11 · L6 : panne d'un site et reprise.  Compte COVOIT, après 10_distribution.sql.
-- La panne est celle du site de Grenoble vue du siège : son serveur ne répond plus. Elle est simulée en faisant pointer
-- le lien LIEN_GRENOBLE vers un port où rien n'écoute ; les données du site restent intactes, comme sur un serveur arrêté.
-- Les réservations de test ont des identifiants négatifs (-1101 à -1105) et sont supprimées à la fin.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
COLUMN fragment FORMAT A10
COLUMN site FORMAT A10
COLUMN etat FORMAT A60
COLUMN db_link FORMAT A14
COLUMN host FORMAT A28

-- Rejouable : file de reprise, lien rétabli, réservations de test d'une exécution interrompue
BEGIN
  FOR t IN (SELECT table_name FROM user_tables WHERE table_name = 'FILE_REPRISE') LOOP
    EXECUTE IMMEDIATE 'DROP TABLE file_reprise PURGE';
  END LOOP;
END;
/
CREATE TABLE file_reprise (
  id_reservation    NUMBER(10)   CONSTRAINT pk_file_reprise PRIMARY KEY,
  site              VARCHAR2(10) CONSTRAINT nn_reprise_site NOT NULL,
  id_passager       NUMBER(10)   CONSTRAINT nn_reprise_passager NOT NULL,
  id_trajet         NUMBER(10)   CONSTRAINT nn_reprise_trajet NOT NULL,
  date_reservation  DATE         CONSTRAINT nn_reprise_date NOT NULL,
  nb_places         NUMBER(2)    CONSTRAINT nn_reprise_places NOT NULL,
  montant           NUMBER(8,2)  CONSTRAINT nn_reprise_montant NOT NULL,
  statut            VARCHAR2(10) CONSTRAINT nn_reprise_statut NOT NULL,
  id_groupe         VARCHAR2(12),
  mise_en_file      DATE DEFAULT SYSDATE CONSTRAINT nn_reprise_mise NOT NULL
);

CREATE OR REPLACE PROCEDURE l6_lien_grenoble(p_port VARCHAR2) IS
BEGIN
  COMMIT;
  BEGIN EXECUTE IMMEDIATE 'ALTER SESSION CLOSE DATABASE LINK lien_grenoble'; EXCEPTION WHEN OTHERS THEN NULL; END;
  BEGIN EXECUTE IMMEDIATE 'DROP DATABASE LINK lien_grenoble'; EXCEPTION WHEN OTHERS THEN NULL; END;
  EXECUTE IMMEDIATE 'CREATE DATABASE LINK lien_grenoble CONNECT TO covoit_grenoble IDENTIFIED BY "covoit" USING '
    || '''//localhost:' || p_port || '/FREEPDB1''';
END;
/
EXEC l6_lien_grenoble('1521')
DELETE FROM reservation@lien_rennes   WHERE id_reservation BETWEEN -1105 AND -1101;
DELETE FROM reservation@lien_grenoble WHERE id_reservation BETWEEN -1105 AND -1101;
COMMIT;

-- Deux trajets de test : le premier trajet de Rennes et le premier de Grenoble qui ont une place libre
COLUMN t_rennes NEW_VALUE v_t_rennes
COLUMN t_grenoble NEW_VALUE v_t_grenoble
SELECT (SELECT MIN(id_trajet) FROM trajet@lien_rennes WHERE capacite - places_confirmees >= 1 AND debut > SYSDATE) AS t_rennes,
       (SELECT MIN(id_trajet) FROM trajet@lien_grenoble WHERE capacite - places_confirmees >= 1 AND debut > SYSDATE) AS t_grenoble
FROM dual;

PROMPT ################ 1. Régime normal
SELECT fragment, COUNT(*) AS reservations FROM v_reservation_global GROUP BY fragment ORDER BY fragment;

PROMPT == Opération groupée multi-sites (Rennes puis Grenoble) : une transaction distribuée, validée en deux phases
BEGIN
  INSERT INTO reservation@lien_rennes (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe)
  VALUES (-1101, 4822, &v_t_rennes, SYSDATE, 1, 20, 'CONFIRMEE', 'GTEST1');
  INSERT INTO reservation@lien_grenoble (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe)
  VALUES (-1102, 4822, &v_t_grenoble, SYSDATE, 1, 20, 'CONFIRMEE', 'GTEST1');
  COMMIT;
  DBMS_OUTPUT.PUT_LINE('Groupe GTEST1 validé sur les deux sites');
END;
/
SELECT fragment, id_reservation, id_trajet, id_groupe FROM v_reservation_global
WHERE id_reservation BETWEEN -1105 AND -1101 ORDER BY id_reservation DESC;

PROMPT
PROMPT ################ 2. PANNE : le serveur de Grenoble ne répond plus
EXEC l6_lien_grenoble('1599')
SELECT db_link, host FROM user_db_links ORDER BY db_link;

WHENEVER SQLERROR CONTINUE
PROMPT == La vue globale est indisponible tout entière : un fragment manque -> ORA-12541 attendu
SELECT fragment, COUNT(*) AS reservations FROM v_reservation_global GROUP BY fragment ORDER BY fragment;
WHENEVER SQLERROR EXIT FAILURE

PROMPT == Mode dégradé : les deux autres sites répondent normalement
SELECT 'Rennes' AS site, COUNT(*) AS reservations FROM reservation@lien_rennes
UNION ALL SELECT 'Bordeaux', COUNT(*) FROM reservation@lien_bordeaux;

PROMPT == Opération groupée Rennes + Grenoble pendant la panne : tout ou rien
-- SQL dynamique : un bloc PL/SQL qui cite un objet distant en SQL statique ne compile même pas quand le site est
-- injoignable (ORA-04052), ce qui empêcherait aussi l'étape de Rennes ; ici l'erreur survient à l'exécution.
DECLARE
  v_rennes NUMBER;
BEGIN
  EXECUTE IMMEDIATE 'INSERT INTO reservation@lien_rennes (id_reservation, id_passager, id_trajet, date_reservation,'
    || ' nb_places, montant, statut, id_groupe) VALUES (-1103, 4822, &v_t_rennes, SYSDATE, 1, 20, ''CONFIRMEE'', ''GTEST2'')';
  DBMS_OUTPUT.PUT_LINE('Étape de Rennes écrite (non validée)');
  EXECUTE IMMEDIATE 'INSERT INTO reservation@lien_grenoble (id_reservation, id_passager, id_trajet, date_reservation,'
    || ' nb_places, montant, statut, id_groupe) VALUES (-1104, 4822, &v_t_grenoble, SYSDATE, 1, 20, ''CONFIRMEE'', ''GTEST2'')';
  COMMIT;
EXCEPTION
  WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Étape de Grenoble refusée : ' || REGEXP_SUBSTR(SQLERRM, '^[^' || CHR(10) || ']*'));
    ROLLBACK;
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM reservation@lien_rennes WHERE id_groupe = ''GTEST2''' INTO v_rennes;
    DBMS_OUTPUT.PUT_LINE('Après annulation : ' || v_rennes || ' étape du groupe GTEST2 à Rennes (rien n''est resté à moitié)');
END;
/

PROMPT == Le siège met en file la réservation destinée à Grenoble, pour la rejouer à la reprise
INSERT INTO file_reprise (id_reservation, site, id_passager, id_trajet, date_reservation, nb_places, montant, statut)
VALUES (-1105, 'Grenoble', 4822, &v_t_grenoble, SYSDATE, 1, 20, 'CONFIRMEE');
COMMIT;
SELECT site, COUNT(*) AS en_attente FROM file_reprise GROUP BY site;

PROMPT == Pendant ce temps, le site de Grenoble continue de servir ses propres agents (autonomie locale)
CONNECT covoit_grenoble/covoit@//localhost:1521/FREEPDB1
@@_format.sql
INSERT INTO reservation (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut)
VALUES (-1104, 4822, &v_t_grenoble, SYSDATE, 1, 20, 'CONFIRMEE');
COMMIT;
SELECT COUNT(*) AS reservations_locales_grenoble FROM reservation;

CONNECT covoit/covoit@//localhost:1521/FREEPDB1
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
COLUMN fragment FORMAT A10
COLUMN site FORMAT A10
COLUMN db_link FORMAT A14
COLUMN host FORMAT A28

PROMPT
PROMPT ################ 3. REPRISE : le serveur de Grenoble répond de nouveau
EXEC l6_lien_grenoble('1521')
SELECT db_link, host FROM user_db_links ORDER BY db_link;

PROMPT == Rejeu de la file : insertion sur le site et vidage de la file dans la même transaction distribuée
DECLARE
  v_n NUMBER;
BEGIN
  INSERT INTO reservation@lien_grenoble (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe)
  SELECT id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut, id_groupe
  FROM file_reprise WHERE site = 'Grenoble';
  v_n := SQL%ROWCOUNT;
  DELETE FROM file_reprise WHERE site = 'Grenoble';
  COMMIT;
  DBMS_OUTPUT.PUT_LINE(v_n || ' réservation rejouée sur Grenoble');
END;
/
SELECT COUNT(*) AS file_restante FROM file_reprise;

PROMPT == La vue globale est de nouveau complète ; elle contient la réservation passée localement pendant la panne et celle de la file
SELECT fragment, COUNT(*) AS reservations FROM v_reservation_global GROUP BY fragment ORDER BY fragment;
SELECT fragment, id_reservation, id_groupe FROM v_reservation_global
WHERE id_reservation BETWEEN -1105 AND -1101 ORDER BY id_reservation DESC;

PROMPT == Aucune transaction distribuée restée en doute (DBA_2PC_PENDING)
SELECT COUNT(*) AS transactions_en_doute FROM dba_2pc_pending;

PROMPT
PROMPT ################ 4. Nettoyage des réservations de test
DELETE FROM reservation@lien_rennes   WHERE id_reservation BETWEEN -1105 AND -1101;
DELETE FROM reservation@lien_grenoble WHERE id_reservation BETWEEN -1105 AND -1101;
COMMIT;
SELECT fragment, COUNT(*) AS reservations FROM v_reservation_global GROUP BY fragment ORDER BY fragment;
DROP PROCEDURE l6_lien_grenoble;
DROP TABLE file_reprise PURGE;
EXIT

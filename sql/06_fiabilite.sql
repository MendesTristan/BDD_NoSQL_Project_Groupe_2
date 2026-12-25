@@_format.sql
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

BEGIN
  EXECUTE IMMEDIATE 'CREATE TABLE audit_reservation (
    horodatage TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    acteur VARCHAR2(128) NOT NULL, operation VARCHAR2(10) NOT NULL,
    id_avant NUMBER, id_apres NUMBER, trajet_avant NUMBER, trajet_apres NUMBER,
    statut_avant VARCHAR2(10), statut_apres VARCHAR2(10),
    places_avant NUMBER, places_apres NUMBER, montant_avant NUMBER, montant_apres NUMBER)';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_reservation_audit
AFTER INSERT OR UPDATE OR DELETE ON reservation
FOR EACH ROW
DECLARE
  v_operation audit_reservation.operation%TYPE;
BEGIN
  IF INSERTING THEN
    v_operation := 'INSERT';
  ELSIF UPDATING THEN
    v_operation := 'UPDATE';
  ELSE
    v_operation := 'DELETE';
  END IF;
  INSERT INTO audit_reservation (
    acteur, operation, id_avant, id_apres, trajet_avant, trajet_apres,
    statut_avant, statut_apres, places_avant, places_apres, montant_avant, montant_apres
  ) VALUES (
    SYS_CONTEXT('USERENV', 'SESSION_USER'),
    v_operation,
    :OLD.id_reservation, :NEW.id_reservation, :OLD.id_trajet, :NEW.id_trajet,
    :OLD.statut, :NEW.statut, :OLD.nb_places, :NEW.nb_places, :OLD.montant, :NEW.montant
  );
END;
/

CREATE OR REPLACE TRIGGER trg_reservation_regles
BEFORE INSERT OR UPDATE OR DELETE ON reservation
FOR EACH ROW
DECLARE
  v_avant NUMBER := 0;
  v_apres NUMBER := 0;
  v_delta NUMBER;
  v_trouves NUMBER := 0;
BEGIN
  IF :OLD.statut = 'CONFIRMEE' THEN v_avant := :OLD.nb_places; END IF;
  IF :NEW.statut = 'CONFIRMEE' THEN v_apres := :NEW.nb_places; END IF;

  -- Ordre commun lors d'un changement de trajet. Aucun accès à la table mutante.
  FOR t IN (SELECT id_trajet, debut FROM trajet
            WHERE id_trajet IN (:OLD.id_trajet, :NEW.id_trajet)
            ORDER BY id_trajet FOR UPDATE) LOOP
    v_delta := 0;
    IF t.id_trajet = :OLD.id_trajet THEN v_delta := -v_avant; END IF;
    IF t.id_trajet = :NEW.id_trajet THEN
      v_trouves := 1;
      IF :NEW.date_reservation > t.debut THEN
        RAISE_APPLICATION_ERROR(-20041, 'Réservation après le départ');
      END IF;
      v_delta := v_delta + v_apres;
    END IF;
    -- Une annulation reste possible même sur un trajet historiquement surchargé.
    IF v_delta <> 0 THEN
      UPDATE trajet SET places_confirmees = places_confirmees + v_delta
      WHERE id_trajet = t.id_trajet
        AND (v_delta < 0 OR places_confirmees + v_delta <= capacite);
      IF SQL%ROWCOUNT = 0 THEN
        RAISE_APPLICATION_ERROR(-20042, 'Capacité dépassée pour le trajet ' || t.id_trajet);
      END IF;
    END IF;
  END LOOP;
  IF NOT DELETING AND v_trouves = 0 THEN
    RAISE_APPLICATION_ERROR(-20043, 'Trajet inconnu');
  END IF;
END;
/

DECLARE
  v_max NUMBER;
BEGIN
  SELECT NVL(MAX(id_reservation), 0) + 1 INTO v_max FROM reservation;
  EXECUTE IMMEDIATE 'CREATE SEQUENCE seq_reservation START WITH ' || v_max;
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE PACKAGE pkg_reservation AS
  PROCEDURE reserver_groupe(
    p_groupe IN groupe_reservation.id_groupe%TYPE,
    p_passager IN passager.id_passager%TYPE,
    p_trajets IN SYS.ODCINUMBERLIST,
    p_places IN PLS_INTEGER,
    p_date IN DATE DEFAULT SYSDATE
  );
END pkg_reservation;
/

CREATE OR REPLACE PACKAGE BODY pkg_reservation AS
  PROCEDURE reserver_groupe(
    p_groupe IN groupe_reservation.id_groupe%TYPE,
    p_passager IN passager.id_passager%TYPE,
    p_trajets IN SYS.ODCINUMBERLIST,
    p_places IN PLS_INTEGER,
    p_date IN DATE DEFAULT SYSDATE
  ) IS
    v_sites NUMBER;
    v_trajets NUMBER;
  BEGIN
    SAVEPOINT debut_groupe;
    IF p_trajets IS NULL OR p_trajets.COUNT < 2 OR p_places IS NULL
       OR p_places NOT BETWEEN 1 AND 8 OR p_date IS NULL THEN
      RAISE_APPLICATION_ERROR(-20044, 'Paramètres du groupe invalides');
    END IF;
    SELECT COUNT(*), COUNT(DISTINCT id_agence) INTO v_trajets, v_sites
    FROM trajet WHERE id_trajet IN (SELECT column_value FROM TABLE(p_trajets));
    IF v_trajets <> p_trajets.COUNT OR v_sites < 2 THEN
      RAISE_APPLICATION_ERROR(-20045, 'Trajets distincts sur au moins deux sites requis');
    END IF;
    INSERT INTO groupe_reservation VALUES (p_groupe, p_passager);
    v_trajets := 0;
    FOR t IN (SELECT id_trajet, prix_unitaire FROM trajet
              WHERE id_trajet IN (SELECT column_value FROM TABLE(p_trajets))
              ORDER BY id_trajet FOR UPDATE) LOOP
      INSERT INTO reservation (id_reservation, id_passager, id_trajet, date_reservation,
                               nb_places, montant, statut, id_groupe)
      VALUES (seq_reservation.NEXTVAL, p_passager, t.id_trajet, p_date,
              p_places, p_places * t.prix_unitaire, 'CONFIRMEE', p_groupe);
      v_trajets := v_trajets + 1;
    END LOOP;
    IF v_trajets <> p_trajets.COUNT THEN
      RAISE_APPLICATION_ERROR(-20045, 'Trajet disparu pendant la réservation');
    END IF;
  EXCEPTION
    WHEN OTHERS THEN
      ROLLBACK TO debut_groupe;
      RAISE;
  END reserver_groupe;
END pkg_reservation;
/

SELECT name, line, text FROM user_errors
WHERE name IN ('PKG_RESERVATION', 'TRG_RESERVATION_REGLES', 'TRG_RESERVATION_AUDIT');
DECLARE
  v_erreurs NUMBER;
BEGIN
  SELECT COUNT(*) INTO v_erreurs FROM user_objects
  WHERE object_name IN ('PKG_RESERVATION', 'TRG_RESERVATION_REGLES', 'TRG_RESERVATION_AUDIT')
    AND status <> 'VALID';
  IF v_erreurs > 0 THEN RAISE_APPLICATION_ERROR(-20046, 'Compilation L4 échouée'); END IF;
END;
/

PROMPT == L4 : essais transactionnels sur deux trajets de test
DECLARE
  v_passager NUMBER;
  v_categorie categorie.code_categorie%TYPE;
  v_nombre NUMBER;
  v_audit NUMBER;
  v_places NUMBER;
BEGIN
  SELECT MIN(id_passager) INTO v_passager FROM passager;
  SELECT MIN(code_categorie) INTO v_categorie FROM categorie;
  INSERT INTO trajet (id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire)
  VALUES (-2, 'Essai Rennes', v_categorie, 2, SYSDATE + 1, 60, 2, 15);
  INSERT INTO trajet (id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire)
  VALUES (-1, 'Essai Bordeaux', v_categorie, 3, SYSDATE + 1, 60, 1, 30);

  pkg_reservation.reserver_groupe('L4_OK', v_passager, SYS.ODCINUMBERLIST(-2, -1), 1);
  SELECT COUNT(*) INTO v_nombre FROM reservation WHERE id_groupe = 'L4_OK';
  IF v_nombre <> 2 THEN RAISE_APPLICATION_ERROR(-20050, 'Groupe incomplet'); END IF;
  DBMS_OUTPUT.PUT_LINE('Groupe accepté : ' || v_nombre || ' réservations sur deux sites');

  BEGIN
    pkg_reservation.reserver_groupe('L4_REFUS', v_passager, SYS.ODCINUMBERLIST(-2, -1), 1);
    RAISE_APPLICATION_ERROR(-20051, 'Sur-réservation acceptée');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLCODE <> -20042 THEN RAISE; END IF;
      DBMS_OUTPUT.PUT_LINE(SQLERRM);
  END;
  SELECT COUNT(*) INTO v_nombre FROM groupe_reservation WHERE id_groupe = 'L4_REFUS';
  SELECT places_confirmees INTO v_places FROM trajet WHERE id_trajet = -2;
  SELECT COUNT(*) INTO v_audit FROM audit_reservation WHERE trajet_apres IN (-2, -1);
  IF v_nombre <> 0 OR v_places <> 1 OR v_audit <> 2 THEN
    RAISE_APPLICATION_ERROR(-20052, 'Annulation partielle du groupe');
  END IF;
  DBMS_OUTPUT.PUT_LINE('Groupe refusé : zéro groupe, 1 place à Rennes, 2 insertions auditées');

  BEGIN
    UPDATE reservation SET date_reservation = SYSDATE + 2 WHERE id_groupe = 'L4_OK';
    RAISE_APPLICATION_ERROR(-20053, 'Date tardive acceptée');
  EXCEPTION
    WHEN OTHERS THEN
      IF SQLCODE <> -20041 THEN RAISE; END IF;
      DBMS_OUTPUT.PUT_LINE(SQLERRM);
  END;
  UPDATE reservation SET statut = 'ANNULEE' WHERE id_groupe = 'L4_OK' AND id_trajet = -1;
  SELECT places_confirmees INTO v_places FROM trajet WHERE id_trajet = -1;
  IF v_places <> 0 THEN RAISE_APPLICATION_ERROR(-20054, 'Place non libérée'); END IF;
END;
/
SELECT acteur, operation, trajet_apres, statut_avant, statut_apres, places_avant, places_apres
FROM audit_reservation WHERE trajet_apres IN (-2, -1) ORDER BY horodatage;
SELECT id_trajet, capacite, places_confirmees FROM trajet WHERE id_trajet IN (-2, -1);
ROLLBACK;

PROMPT == Contrôle du compteur sur tous les trajets
DECLARE
  v_ecarts NUMBER;
BEGIN
  SELECT COUNT(*) INTO v_ecarts FROM trajet t
  LEFT JOIN (SELECT id_trajet, SUM(nb_places) AS places FROM reservation
             WHERE statut = 'CONFIRMEE' GROUP BY id_trajet) r ON r.id_trajet = t.id_trajet
  WHERE t.places_confirmees <> NVL(r.places, 0);
  DBMS_OUTPUT.PUT_LINE('Écarts : ' || v_ecarts);
  IF v_ecarts <> 0 THEN RAISE_APPLICATION_ERROR(-20055, 'Compteur incohérent'); END IF;
END;
/
EXIT

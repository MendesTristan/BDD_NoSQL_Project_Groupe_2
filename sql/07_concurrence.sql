@@_format.sql
WHENEVER SQLERROR EXIT FAILURE ROLLBACK

-- La table doit exister avant la compilation du bloc qui la consulte.
BEGIN
  IF '&1' = 'init' THEN
    EXECUTE IMMEDIATE 'CREATE TABLE l4_ventes (session_test CHAR(1) PRIMARY KEY, vendue NUMBER(1))';
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -955 THEN RAISE; END IF;
END;
/

-- Arguments : étape (init, fautive, corrigee, bilan, nettoyage) et session ou scénario.
DECLARE
  v_etape CONSTANT VARCHAR2(20) := '&1';
  v_argument CONSTANT VARCHAR2(20) := '&2';

  PROCEDURE initialiser IS
  BEGIN
    -- Isoler les ventes fautives du catalogue.
    DELETE FROM l4_ventes;
    INSERT INTO trajet (id_trajet, libelle, code_categorie, id_agence, debut, duree_minutes, capacite, prix_unitaire)
    SELECT -7, 'L4 dernière place', MIN(code_categorie), 2, SYSDATE + 1, 60, 1, 20 FROM categorie;
    COMMIT;
  END;

  PROCEDURE vente_fautive IS
    v_disponibles NUMBER;
    v_lectures NUMBER;
  BEGIN
    SELECT t.capacite - (SELECT NVL(SUM(vendue), 0) FROM l4_ventes)
    INTO v_disponibles FROM trajet t WHERE t.id_trajet = -7;
    DBMS_OUTPUT.PUT_LINE('Places disponibles à la lecture : ' || v_disponibles);
    IF v_disponibles <> 1 THEN RAISE_APPLICATION_ERROR(-20060, 'Lecture inattendue'); END IF;

    -- Synchroniser les deux lectures avant la vente, sans verrouiller la capacité.
    INSERT INTO l4_ventes VALUES (v_argument, 0);
    COMMIT;
    FOR essai IN 1..120 LOOP
      SELECT COUNT(*) INTO v_lectures FROM l4_ventes;
      EXIT WHEN v_lectures = 2;
      DBMS_SESSION.SLEEP(0.25);
    END LOOP;
    IF v_lectures <> 2 THEN RAISE_APPLICATION_ERROR(-20061, 'Deuxième session absente'); END IF;
    UPDATE l4_ventes SET vendue = 1 WHERE session_test = v_argument;
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Vente validée sur la base de la lecture initiale');
  END;

  PROCEDURE vente_corrigee IS
    v_passager NUMBER;
  BEGIN
    SELECT MIN(id_passager) INTO v_passager FROM passager;
    INSERT INTO reservation (id_reservation, id_passager, id_trajet, date_reservation, nb_places, montant, statut)
    VALUES (seq_reservation.NEXTVAL, v_passager, -7, SYSDATE, 1, 20, 'CONFIRMEE');
    DBMS_OUTPUT.PUT_LINE('Place attribuée, verrou conservé pendant 5 secondes');
    DBMS_SESSION.SLEEP(5);
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Vente validée');
  EXCEPTION
    WHEN OTHERS THEN
      ROLLBACK;
      IF SQLCODE <> -20042 THEN RAISE; END IF;
      DBMS_OUTPUT.PUT_LINE('Vente refusée : ' || SQLERRM);
  END;

  PROCEDURE bilan IS
    v_ventes NUMBER;
    v_compteur NUMBER;
    v_capacite NUMBER;
  BEGIN
    SELECT capacite, places_confirmees INTO v_capacite, v_compteur FROM trajet WHERE id_trajet = -7;
    IF v_argument = 'fautive' THEN
      SELECT SUM(vendue) INTO v_ventes FROM l4_ventes;
      DBMS_OUTPUT.PUT_LINE('Sans verrou : ' || v_ventes || ' ventes pour ' || v_capacite || ' place');
      IF NVL(v_ventes, 0) <> 2 OR v_compteur <> 0 THEN
        RAISE_APPLICATION_ERROR(-20062, 'Anomalie non reproduite');
      END IF;
    ELSE
      SELECT COUNT(*) INTO v_ventes FROM reservation WHERE id_trajet = -7 AND statut = 'CONFIRMEE';
      DBMS_OUTPUT.PUT_LINE('Avec verrou : ' || v_ventes || ' vente pour ' || v_capacite ||
                           ' place, compteur = ' || v_compteur);
      IF v_ventes <> 1 OR v_compteur <> 1 THEN
        RAISE_APPLICATION_ERROR(-20063, 'Contrôle de capacité en échec');
      END IF;
    END IF;
  END;

  PROCEDURE nettoyer IS
  BEGIN
    DELETE FROM reservation WHERE id_trajet = -7 AND EXISTS (
      SELECT 1 FROM trajet WHERE id_trajet = -7 AND libelle = 'L4 dernière place'
    );
    DELETE FROM trajet WHERE id_trajet = -7 AND libelle = 'L4 dernière place';
    DELETE FROM l4_ventes;
    COMMIT;
  END;
BEGIN
  CASE v_etape
    WHEN 'init' THEN initialiser;
    WHEN 'fautive' THEN vente_fautive;
    WHEN 'corrigee' THEN vente_corrigee;
    WHEN 'bilan' THEN bilan;
    WHEN 'nettoyage' THEN nettoyer;
    ELSE RAISE_APPLICATION_ERROR(-20064, 'Étape de concurrence inconnue');
  END CASE;
END;
/
EXIT

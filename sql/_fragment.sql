-- Construit le fragment d'un site dans son propre schéma.  Appelé par 10_distribution.sql.
-- &1 = compte du site (COVOIT_RENNES...), &2 = id_agence du site.
-- Fragmentation horizontale primaire : TRAJET et PASSAGER par site (site de départ, site de rattachement) ;
-- fragmentation dérivée : RESERVATION suit son TRAJET (le site d'une réservation est celui de son trajet, RG15) ;
-- AGENCE et CATEGORIE, petites et stables, sont répliquées.
CONNECT &1/covoit@//localhost:1521/FREEPDB1
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

BEGIN
  FOR t IN (SELECT table_name FROM user_tables) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS PURGE';
  END LOOP;
END;
/

-- Copies répliquées
CREATE TABLE agence AS SELECT * FROM covoit.agence;
ALTER TABLE agence ADD CONSTRAINT pk_agence PRIMARY KEY (id_agence);
CREATE TABLE categorie AS SELECT * FROM covoit.categorie;
ALTER TABLE categorie ADD CONSTRAINT pk_categorie PRIMARY KEY (code_categorie);

-- Fragments ; chaque prédicat de fragmentation devient une contrainte CHECK : une ligne d'un autre site est refusée
CREATE TABLE passager AS SELECT * FROM covoit.passager WHERE id_agence = &2;
ALTER TABLE passager ADD (CONSTRAINT pk_passager PRIMARY KEY (id_passager),
  CONSTRAINT uq_passager_email UNIQUE (email),
  CONSTRAINT ck_frag_passager CHECK (id_agence = &2));

CREATE TABLE trajet AS SELECT * FROM covoit.trajet WHERE id_agence = &2;
ALTER TABLE trajet ADD (CONSTRAINT pk_trajet PRIMARY KEY (id_trajet),
  CONSTRAINT ck_frag_trajet CHECK (id_agence = &2),
  CONSTRAINT ck_trajet_capacite CHECK (capacite BETWEEN 1 AND 8),
  CONSTRAINT fk_trajet_categorie FOREIGN KEY (code_categorie) REFERENCES categorie (code_categorie));

CREATE TABLE reservation AS
SELECT r.* FROM covoit.reservation r WHERE r.id_trajet IN (SELECT id_trajet FROM covoit.trajet WHERE id_agence = &2);
-- Pas de clé étrangère vers PASSAGER : 6,7 % des réservations sont celles d'un passager rattaché à un autre site
ALTER TABLE reservation ADD (CONSTRAINT pk_reservation PRIMARY KEY (id_reservation),
  CONSTRAINT ck_resa_montant CHECK (montant >= 0),
  CONSTRAINT ck_resa_statut CHECK (statut IN ('CONFIRMEE', 'ANNULEE')),
  CONSTRAINT fk_resa_trajet FOREIGN KEY (id_trajet) REFERENCES trajet (id_trajet));
CREATE INDEX ix_resa_passager ON reservation (id_passager);

BEGIN DBMS_STATS.GATHER_SCHEMA_STATS(USER); END;
/
SELECT SYS_CONTEXT('USERENV', 'SESSION_USER') AS schema_site,
       (SELECT COUNT(*) FROM passager) AS passagers, (SELECT COUNT(*) FROM trajet) AS trajets,
       (SELECT COUNT(*) FROM reservation) AS reservations FROM dual;

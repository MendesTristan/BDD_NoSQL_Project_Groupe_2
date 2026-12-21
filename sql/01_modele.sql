-- 01 · L1 : création du modèle relationnel.  Compte COVOIT.
-- Les numéros RGnn renvoient aux règles de gestion de docs/01_modele.md
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE

-- Rejouable : on vide le schéma avant de recréer
BEGIN
  FOR m IN (SELECT mview_name FROM user_mviews) LOOP
    EXECUTE IMMEDIATE 'DROP MATERIALIZED VIEW ' || m.mview_name;
  END LOOP;
  FOR t IN (SELECT table_name FROM user_tables) LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS PURGE';
  END LOOP;
  FOR s IN (SELECT sequence_name FROM user_sequences WHERE sequence_name NOT LIKE 'ISEQ$$%') LOOP
    EXECUTE IMMEDIATE 'DROP SEQUENCE ' || s.sequence_name;
  END LOOP;
END;
/

-- RG01, RG02 : un siège, trois sites ; chaque site dépend du siège (association réflexive)
CREATE TABLE agence (
  id_agence       NUMBER(3)          CONSTRAINT pk_agence PRIMARY KEY,
  nom             VARCHAR2(60 CHAR)  CONSTRAINT nn_agence_nom NOT NULL,
  ville           VARCHAR2(60 CHAR)  CONSTRAINT nn_agence_ville NOT NULL,
  role            VARCHAR2(10 CHAR)  CONSTRAINT nn_agence_role NOT NULL,
  id_agence_mere  NUMBER(3),
  CONSTRAINT uq_agence_ville UNIQUE (ville),
  CONSTRAINT ck_agence_role  CHECK (role IN ('siège', 'site')),
  CONSTRAINT fk_agence_mere  FOREIGN KEY (id_agence_mere) REFERENCES agence (id_agence),
  CONSTRAINT ck_agence_hierarchie CHECK ((role = 'siège' AND id_agence_mere IS NULL)
                                      OR (role = 'site'  AND id_agence_mere IS NOT NULL))
);

CREATE TABLE categorie (
  code_categorie  VARCHAR2(20 CHAR)  CONSTRAINT pk_categorie PRIMARY KEY
);

-- RG03 à RG05 : une ligne par personne ; adresse normalisée et unique ; rattachement à un site
CREATE TABLE passager (
  id_passager       NUMBER(10)         CONSTRAINT pk_passager PRIMARY KEY,
  nom               VARCHAR2(60 CHAR)  CONSTRAINT nn_passager_nom NOT NULL,
  prenom            VARCHAR2(60 CHAR)  CONSTRAINT nn_passager_prenom NOT NULL,
  email             VARCHAR2(120 CHAR),
  telephone         VARCHAR2(10 CHAR),
  id_agence         NUMBER(3)          CONSTRAINT nn_passager_agence NOT NULL,
  date_inscription  DATE               CONSTRAINT nn_passager_inscription NOT NULL,
  CONSTRAINT uq_passager_email     UNIQUE (email),
  CONSTRAINT ck_passager_email     CHECK (email = LOWER(REPLACE(email, ' ')) AND email LIKE '_%@_%.__%'),
  CONSTRAINT ck_passager_telephone CHECK (REGEXP_LIKE(telephone, '^0[0-9]{9}$')),
  CONSTRAINT ck_passager_site      CHECK (id_agence <> 1),
  CONSTRAINT fk_passager_agence    FOREIGN KEY (id_agence) REFERENCES agence (id_agence)
);

-- Trace de la fusion des doublons : aucun identifiant source n'est perdu
CREATE TABLE passager_alias (
  id_passager_source  NUMBER(10)  CONSTRAINT pk_passager_alias PRIMARY KEY,
  id_passager         NUMBER(10)  CONSTRAINT nn_alias_passager NOT NULL,
  email_source        VARCHAR2(120 CHAR),
  CONSTRAINT fk_alias_passager FOREIGN KEY (id_passager) REFERENCES passager (id_passager) ON DELETE CASCADE
);

-- RG06 à RG08
CREATE TABLE trajet (
  id_trajet          NUMBER(10)         CONSTRAINT pk_trajet PRIMARY KEY,
  libelle            VARCHAR2(80 CHAR)  CONSTRAINT nn_trajet_libelle NOT NULL,
  code_categorie     VARCHAR2(20 CHAR)  CONSTRAINT nn_trajet_categorie NOT NULL,
  id_agence          NUMBER(3)          CONSTRAINT nn_trajet_agence NOT NULL,
  debut              DATE               CONSTRAINT nn_trajet_debut NOT NULL,
  duree_minutes      NUMBER(4)          CONSTRAINT nn_trajet_duree NOT NULL,
  capacite           NUMBER(2)          CONSTRAINT nn_trajet_capacite NOT NULL,
  prix_unitaire      NUMBER(7,2)        CONSTRAINT nn_trajet_prix NOT NULL,
  -- dénormalisation assumée (L3) : compteur tenu à jour par trigger (L4)
  places_confirmees  NUMBER(4) DEFAULT 0 CONSTRAINT nn_trajet_places NOT NULL,
  CONSTRAINT ck_trajet_duree    CHECK (duree_minutes > 0),
  CONSTRAINT ck_trajet_capacite CHECK (capacite BETWEEN 1 AND 8),
  CONSTRAINT ck_trajet_prix     CHECK (prix_unitaire >= 0),
  CONSTRAINT ck_trajet_places   CHECK (places_confirmees >= 0),
  CONSTRAINT ck_trajet_site     CHECK (id_agence <> 1),
  CONSTRAINT fk_trajet_agence    FOREIGN KEY (id_agence) REFERENCES agence (id_agence),
  CONSTRAINT fk_trajet_categorie FOREIGN KEY (code_categorie) REFERENCES categorie (code_categorie)
);

-- RG11 : une opération groupée appartient à un seul passager
CREATE TABLE groupe_reservation (
  id_groupe    VARCHAR2(12 CHAR)  CONSTRAINT pk_groupe PRIMARY KEY,
  id_passager  NUMBER(10)         CONSTRAINT nn_groupe_passager NOT NULL,
  CONSTRAINT uq_groupe_passager UNIQUE (id_groupe, id_passager),
  CONSTRAINT fk_groupe_passager FOREIGN KEY (id_passager) REFERENCES passager (id_passager)
);

-- RG09, RG10 : association porteuse entre PASSAGER et TRAJET
CREATE TABLE reservation (
  id_reservation    NUMBER(10)        CONSTRAINT pk_reservation PRIMARY KEY,
  id_passager       NUMBER(10)        CONSTRAINT nn_resa_passager NOT NULL,
  id_trajet         NUMBER(10)        CONSTRAINT nn_resa_trajet NOT NULL,
  date_reservation  DATE              CONSTRAINT nn_resa_date NOT NULL,
  nb_places         NUMBER(2)         CONSTRAINT nn_resa_places NOT NULL,
  montant           NUMBER(8,2)       CONSTRAINT nn_resa_montant NOT NULL,
  statut            VARCHAR2(10 CHAR) CONSTRAINT nn_resa_statut NOT NULL,
  id_groupe         VARCHAR2(12 CHAR),
  CONSTRAINT ck_resa_places   CHECK (nb_places BETWEEN 1 AND 8),
  CONSTRAINT ck_resa_montant  CHECK (montant >= 0),
  CONSTRAINT ck_resa_statut   CHECK (statut IN ('CONFIRMEE', 'ANNULEE')),
  CONSTRAINT fk_resa_passager FOREIGN KEY (id_passager) REFERENCES passager (id_passager),
  CONSTRAINT fk_resa_trajet   FOREIGN KEY (id_trajet) REFERENCES trajet (id_trajet),
  -- clé composée : interdit un groupe partagé entre deux passagers
  CONSTRAINT fk_resa_groupe   FOREIGN KEY (id_groupe, id_passager) REFERENCES groupe_reservation (id_groupe, id_passager)
);

-- Rejets tracés : la ligne source, telle que lue, avec son motif
CREATE TABLE reservation_rejetee (
  id_reservation    NUMBER(10)        CONSTRAINT pk_resa_rejetee PRIMARY KEY,
  id_passager       NUMBER(10),
  id_trajet         NUMBER(10),
  date_reservation  DATE,
  nb_places         NUMBER(4),
  montant           NUMBER(8,2),
  statut            VARCHAR2(20 CHAR),
  id_groupe         VARCHAR2(12 CHAR),
  motif             VARCHAR2(30 CHAR) CONSTRAINT nn_rejet_motif NOT NULL,
  date_rejet        DATE DEFAULT SYSDATE CONSTRAINT nn_rejet_date NOT NULL,
  CONSTRAINT ck_rejet_motif CHECK (motif IN ('TRAJET_INEXISTANT', 'MONTANT_NEGATIF', 'DATE_APRES_DEPART'))
);

-- Défauts conservés mais signalés (lignes valides au sens du sujet)
CREATE TABLE anomalie_donnee (
  type_anomalie  VARCHAR2(40 CHAR)  CONSTRAINT nn_anomalie_type NOT NULL,
  id_objet       NUMBER(10)         CONSTRAINT nn_anomalie_objet NOT NULL,
  detail         VARCHAR2(200 CHAR),
  CONSTRAINT pk_anomalie PRIMARY KEY (type_anomalie, id_objet)
);

SELECT table_name, constraint_type, COUNT(*) AS nb
FROM   user_constraints GROUP BY table_name, constraint_type ORDER BY 1, 2;
EXIT

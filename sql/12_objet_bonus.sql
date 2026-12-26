-- 12 · Bonus objet-relationnel : héritage et méthode redéfinie.  Compte COVOIT.
-- Simulation tarifaire (hypothèse de travail, absente des données) : +20 % sur les trajets de vacances.
@@_format.sql
WHENEVER SQLERROR EXIT FAILURE
BEGIN
  FOR t IN (SELECT table_name FROM user_object_tables WHERE table_name = 'OFFRE') LOOP EXECUTE IMMEDIATE 'DROP TABLE offre PURGE'; END LOOP;
  FOR t IN (SELECT type_name FROM user_types WHERE type_name = 'T_OFFRE_VACANCES') LOOP EXECUTE IMMEDIATE 'DROP TYPE t_offre_vacances FORCE'; END LOOP;
  FOR t IN (SELECT type_name FROM user_types WHERE type_name = 'T_OFFRE') LOOP EXECUTE IMMEDIATE 'DROP TYPE t_offre FORCE'; END LOOP;
END;
/
CREATE TYPE t_offre AS OBJECT (
  id_trajet NUMBER(10), prix_unitaire NUMBER(7,2), capacite NUMBER(2),
  MEMBER FUNCTION recette_max RETURN NUMBER
) NOT FINAL;
/
CREATE TYPE BODY t_offre AS
  MEMBER FUNCTION recette_max RETURN NUMBER IS BEGIN RETURN prix_unitaire * capacite; END;
END;
/
CREATE TYPE t_offre_vacances UNDER t_offre (
  majoration_pct NUMBER(3),
  OVERRIDING MEMBER FUNCTION recette_max RETURN NUMBER
);
/
CREATE TYPE BODY t_offre_vacances AS
  OVERRIDING MEMBER FUNCTION recette_max RETURN NUMBER IS
  BEGIN RETURN (SELF AS t_offre).recette_max() * (1 + majoration_pct / 100); END;
END;
/
CREATE TABLE offre OF t_offre (CONSTRAINT pk_offre PRIMARY KEY (id_trajet));
INSERT INTO offre SELECT CASE code_categorie WHEN 'vacances' THEN t_offre_vacances(id_trajet, prix_unitaire, capacite, 20)
                                             ELSE t_offre(id_trajet, prix_unitaire, capacite) END
FROM trajet WHERE debut >= DATE '2026-07-01' AND debut < DATE '2026-08-01';
COMMIT;
COLUMN type_offre FORMAT A12
PROMPT == Polymorphisme : la même méthode, deux calculs
SELECT CASE WHEN VALUE(o) IS OF (t_offre_vacances) THEN 'vacances' ELSE 'standard' END AS type_offre, COUNT(*) AS trajets,
       ROUND(SUM(o.prix_unitaire * o.capacite)) AS sans_majoration, ROUND(SUM(o.recette_max())) AS recette_max
FROM offre o GROUP BY CASE WHEN VALUE(o) IS OF (t_offre_vacances) THEN 'vacances' ELSE 'standard' END ORDER BY 1;
EXIT

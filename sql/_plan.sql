-- Affiche le plan réel (ALLSTATS LAST) de la dernière exécution de la requête marquée /* &1 */.
-- La colonne Buffers donne les blocs lus par chaque opération.
SET FEEDBACK OFF
COLUMN sql_id NEW_VALUE v_sql_id NOPRINT
SELECT sql_id FROM v$sql
WHERE sql_text LIKE 'SELECT /*+ gather_plan_statistics */ /* &1 */%' AND ROWNUM = 1;
SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY_CURSOR('&v_sql_id', NULL, 'ALLSTATS LAST'));
SET FEEDBACK ON

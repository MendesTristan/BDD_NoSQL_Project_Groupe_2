// L6 · Panne du shard de Grenoble (conteneur arrêté par lancer_nosql.py avant ce script).
const covoit = db.getSiblingDB("covoit");
const phase = typeof PHASE === "undefined" ? "panne" : PHASE;
const essai = (libelle, f) => {
  const t0 = Date.now();
  try { print(`  ${libelle.padEnd(58)} ${String(f()).padStart(7)}   (${Date.now() - t0} ms)`); }
  catch (e) { print(`  ${libelle.padEnd(58)} ÉCHEC ${e.codeName || e.name} (${Date.now() - t0} ms)`); }
};
print(`== ${phase === "panne" ? "PANNE : rs_grenoble arrêté" : "REPRISE : rs_grenoble redémarré"}`);
essai("Agent de Rennes : réservations de Rennes (un seul shard)",
      () => covoit.reservations.find({ site: "Rennes" }).maxTimeMS(15000).itcount());
essai("Agent de Grenoble : réservations de Grenoble",
      () => covoit.reservations.find({ site: "Grenoble" }).maxTimeMS(15000).itcount());
essai("Historique du passager 4822 (trois shards)",
      () => covoit.reservations.find({ id_passager: 4822 }).maxTimeMS(15000).itcount());
essai("Le même, avec allowPartialResults",
      () => covoit.reservations.find({ id_passager: 4822 }).allowPartialResults().maxTimeMS(15000).itcount());

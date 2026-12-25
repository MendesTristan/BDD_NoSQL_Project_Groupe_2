// L6 · Mesures qui justifient la clé de sharding (exécuté sur le routeur mongos, après l'import).
const covoit = db.getSiblingDB("covoit");
const config = db.getSiblingDB("config");
const pct = (n, total) => (100 * n / total).toFixed(1) + " %";
const total = covoit.reservations.countDocuments();
print(`Documents : reservations ${total}, reservations_hachees ${covoit.reservations_hachees.countDocuments()}`);

print("\n################ 1. Répartition mesurée des réservations par site (le site d'une réservation est celui de son trajet)");
covoit.reservations.aggregate([{ $group: { _id: "$site", n: { $sum: 1 } } }, { $sort: { n: -1 } }])
  .forEach(d => print(`  ${d._id.padEnd(10)} ${String(d.n).padStart(7)}  ${pct(d.n, total)}`));

print("\n################ 2. Clés candidates : cardinalité et fréquence de la valeur la plus courante");
for (const champ of ["site", "id_passager", "id_trajet", "_id"]) {
  const r = covoit.reservations.aggregate([
    { $group: { _id: "$" + champ, n: { $sum: 1 } } },
    { $group: { _id: null, valeurs: { $sum: 1 }, max: { $max: "$n" } } }], { allowDiskUse: true }).next();
  print(`  ${champ.padEnd(12)} ${String(r.valeurs).padStart(7)} valeurs distinctes ; la plus fréquente : ${r.max} documents (${pct(r.max, total)})`);
}
const pic = covoit.reservations.aggregate([
  { $group: { _id: { $dateToString: { format: "%Y-%m-%d", date: "$date_reservation" } }, n: { $sum: 1 } } },
  { $sort: { n: -1 } }, { $limit: 1 }]).next();
print(`  date_reservation : croissante ; jour le plus chargé ${pic._id} (${pic.n} réservations, C4) : une clé sur la date`);
print(`                     enverrait toutes les écritures du pic sur le dernier morceau, donc sur un seul shard`);
print(`  Réservations du ${pic._id} par site (écritures du pic) :`);
covoit.reservations.aggregate([
  { $match: { $expr: { $eq: [{ $dateToString: { format: "%Y-%m-%d", date: "$date_reservation" } }, pic._id] } } },
  { $group: { _id: "$site", n: { $sum: 1 } } }, { $sort: { n: -1 } }])
  .forEach(d => print(`    ${d._id.padEnd(10)} ${String(d.n).padStart(5)}  ${pct(d.n, pic.n)}`));

print("\n################ 3. Où sont les documents : nombre par shard et morceaux (chunks)");
for (const coll of ["reservations", "reservations_hachees"]) {
  const uuid = config.collections.findOne({ _id: "covoit." + coll }).uuid;
  const cle = JSON.stringify(config.collections.findOne({ _id: "covoit." + coll }).key);
  print(`  covoit.${coll}  clé ${cle}`);
  const morceaux = {};
  config.chunks.aggregate([{ $match: { uuid: uuid } }, { $group: { _id: "$shard", n: { $sum: 1 } } }])
    .forEach(c => morceaux[c._id] = c.n);
  covoit[coll].aggregate([{ $collStats: { count: {} } }]).toArray()
    .sort((a, b) => a.shard.localeCompare(b.shard))
    .forEach(s => print(`    ${s.shard.padEnd(12)} ${String(s.count).padStart(7)} documents  ${pct(s.count, total).padStart(7)}   ${morceaux[s.shard] || 0} morceaux`));
}

print("\n################ 4. Routage des requêtes métier (explain executionStats)");
covoit.reservations.createIndex({ id_passager: 1 });
covoit.reservations_hachees.createIndex({ id_passager: 1 });
covoit.reservations_hachees.createIndex({ site: 1, id_trajet: 1 });
const trajet = covoit.reservations.aggregate([{ $match: { site: "Rennes" } },
  { $group: { _id: "$id_trajet", n: { $sum: 1 } } }, { $sort: { n: -1, _id: 1 } }, { $limit: 1 }]).next()._id;
const requetes = [
  ["Passagers d'un trajet (manifeste du conducteur)", { site: "Rennes", id_trajet: trajet }],
  ["Réservations confirmées d'un site (agent de Rennes)", { site: "Rennes", statut: "CONFIRMEE" }],
  ["Une réservation par son identifiant", { _id: 4242 }],
  ["Historique d'un passager (4822, trois sites)", { id_passager: 4822 }],
];
for (const coll of ["reservations", "reservations_hachees"]) {
  print(`  covoit.${coll}`);
  for (const [libelle, filtre] of requetes) {
    const e = covoit[coll].find(filtre).explain("executionStats");
    const plan = e.queryPlanner.winningPlan;
    const shards = (plan.shards || []).map(s => s.shardName).join(", ");
    print(`    ${libelle.padEnd(52)} ${plan.stage.padEnd(12)} ${String(e.executionStats.nReturned).padStart(6)} docs   shards : ${shards}`);
  }
}
print(`  (trajet de Rennes le plus réservé : ${trajet})`);

print("\n################ 5. Zones en vigueur");
config.tags.find({ ns: "covoit.reservations" }).sort({ tag: 1 })
  .forEach(t => print(`  ${t.tag.padEnd(10)} de ${EJSON.stringify(t.min)} à ${EJSON.stringify(t.max)}`));

// L6 · Préparation de la collection shardée, avant l'import (exécuté sur le routeur mongos).
// Clé retenue : { site: 1, id_trajet: 1 }, avec une zone par site : chaque réservation est rangée sur le shard
// du site de son trajet, comme dans la fragmentation Oracle (RG15).
// Collection témoin : reservations_hachees, clé hachée sur _id, pour comparer sur les mêmes données.
const covoit = db.getSiblingDB("covoit");
covoit.dropDatabase();

print("== Zones : un shard par site");
// Zones contiguës qui couvrent tout l'espace des clés (sites dans l'ordre alphabétique) : aucun morceau hors zone,
// donc aucune bordure laissée sur un autre shard. Avec des zones limitées à chaque site ({site, MinKey} à {site, MaxKey}),
// le morceau au-delà de Rennes restait sur rs_grenoble et la requête « site = Rennes » touchait deux shards.
const zones = [["rs_bordeaux", "Bordeaux", { site: MinKey, id_trajet: MinKey }, { site: "Grenoble", id_trajet: MinKey }],
               ["rs_grenoble", "Grenoble", { site: "Grenoble", id_trajet: MinKey }, { site: "Rennes", id_trajet: MinKey }],
               ["rs_rennes", "Rennes", { site: "Rennes", id_trajet: MinKey }, { site: MaxKey, id_trajet: MaxKey }]];
for (const [shard, site, min, max] of zones) {
  sh.addShardToZone(shard, site);
  sh.updateZoneKeyRange("covoit.reservations", min, max, site);
}
db.getSiblingDB("config").shards.find({}, { _id: 1, tags: 1 }).sort({ _id: 1 })
  .forEach(s => print(`  ${s._id.padEnd(12)} zone ${s.tags.join(", ")}`));

print("== Sharding des deux collections");
printjson(sh.shardCollection("covoit.reservations", { site: 1, id_trajet: 1 }).collectionsharded);
printjson(sh.shardCollection("covoit.reservations_hachees", { _id: "hashed" }).collectionsharded);

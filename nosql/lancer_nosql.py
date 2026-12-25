"""Étapes NoSQL, appelées par executer.py (python executer.py mongo).

mongo : L6, une collection MongoDB shardée par site. Un cluster de cinq conteneurs mongo:7 est recréé à chaque
lancement : un serveur de configuration, un shard par site (Rennes, Bordeaux, Grenoble) et un routeur mongos.
Les réservations sont exportées de la base Oracle (conteneur oracle-bdd, étapes 00 à 02 déjà exécutées) : ce sont
les opérations valides, après traitement des défauts par L2.
Sortie : resultats/mongo.txt.
"""
import json
import pathlib
import subprocess
import time

ICI = pathlib.Path(__file__).resolve().parent
RACINE = ICI.parent
GENERE = ICI / "genere"
RESULTATS = RACINE / "resultats"
ORACLE = "oracle-bdd"
IMAGE = "mongo:7"
RESEAU = "covoit-nosql"
CFG = "covoit-mongo-cfg"
ROUTEUR = "covoit-mongos"
SHARDS = {"Rennes": "covoit-mongo-rennes", "Bordeaux": "covoit-mongo-bordeaux", "Grenoble": "covoit-mongo-grenoble"}


def docker(*args, entree=None, verifier=True):
    r = subprocess.run(["docker", *args], input=entree, capture_output=True, encoding="utf-8", errors="replace")
    if verifier and r.returncode:
        raise SystemExit(f"ECHEC docker {' '.join(args[:4])}...\n{r.stdout}\n{r.stderr}")
    return r


def mongosh(conteneur, script):
    return docker("exec", conteneur, "mongosh", "--quiet", "--eval", script).stdout.strip()


def attendre(conteneur, script, attendu="true", essais=60):
    for _ in range(essais):
        r = docker("exec", conteneur, "mongosh", "--quiet", "--eval", script, verifier=False)
        if r.returncode == 0 and r.stdout.strip().endswith(attendu):
            return
        time.sleep(1)
    raise SystemExit(f"ECHEC {conteneur} : délai dépassé pour {script}")


def demarrer_cluster():
    """Recrée le cluster : rejouable, aucune donnée conservée d'un lancement à l'autre."""
    for nom in [ROUTEUR, CFG, *SHARDS.values()]:
        docker("rm", "-f", nom, verifier=False)
    if docker("network", "inspect", RESEAU, verifier=False).returncode:
        docker("network", "create", RESEAU)
    commun = ["run", "-d", "--network", RESEAU, "--memory", "512m"]
    docker(*commun, "--name", CFG, IMAGE, "mongod", "--configsvr", "--replSet", "rs_cfg", "--port", "27017",
           "--bind_ip_all", "--wiredTigerCacheSizeGB", "0.25")
    for site, nom in SHARDS.items():
        docker(*commun, "--name", nom, IMAGE, "mongod", "--shardsvr", "--replSet", f"rs_{site.lower()}",
               "--port", "27017", "--bind_ip_all", "--wiredTigerCacheSizeGB", "0.25")
    attendre(CFG, "db.adminCommand({ping: 1}).ok", "1")
    mongosh(CFG, f'rs.initiate({{_id: "rs_cfg", configsvr: true, members: [{{_id: 0, host: "{CFG}:27017"}}]}})')
    for site, nom in SHARDS.items():
        attendre(nom, "db.adminCommand({ping: 1}).ok", "1")
        mongosh(nom, f'rs.initiate({{_id: "rs_{site.lower()}", members: [{{_id: 0, host: "{nom}:27017"}}]}})')
    for nom in [CFG, *SHARDS.values()]:
        attendre(nom, "db.hello().isWritablePrimary")
    docker(*commun, "--name", ROUTEUR, IMAGE, "mongos", "--configdb", f"rs_cfg/{CFG}:27017",
           "--port", "27017", "--bind_ip_all")
    attendre(ROUTEUR, "db.adminCommand({ping: 1}).ok", "1")
    for site, nom in SHARDS.items():
        mongosh(ROUTEUR, f'sh.addShard("rs_{site.lower()}/{nom}:27017")')


def exporter_reservations():
    """Réservations valides, avec leur trajet : aucune donnée personnelle (ni nom, ni courriel, ni téléphone)."""
    requete = """SET HEADING OFF FEEDBACK OFF PAGESIZE 0 LINESIZE 400 TRIMSPOOL ON TERMOUT ON
SELECT r.id_reservation || '|' || a.ville || '|' || r.id_trajet || '|' || r.id_passager || '|'
    || TO_CHAR(r.date_reservation, 'YYYY-MM-DD"T"HH24:MI:SS') || '|' || r.nb_places || '|'
    || TO_CHAR(r.montant, 'FM999990.00') || '|' || r.statut || '|' || r.id_groupe || '|'
    || t.code_categorie || '|' || TO_CHAR(t.debut, 'YYYY-MM-DD"T"HH24:MI:SS') || '|' || t.libelle
FROM reservation r JOIN trajet t ON t.id_trajet = r.id_trajet JOIN agence a ON a.id_agence = t.id_agence
ORDER BY r.id_reservation;
EXIT
"""
    r = subprocess.run(["docker", "exec", "-i", "-e", "NLS_LANG=AMERICAN_AMERICA.AL32UTF8", ORACLE,
                        "sqlplus", "-S", "-L", "covoit/covoit@//localhost:1521/FREEPDB1"],
                       input=requete, capture_output=True, encoding="utf-8")
    lignes = [l for l in r.stdout.splitlines() if l.count("|") == 11]
    if r.returncode or not lignes:
        raise SystemExit(f"ECHEC export Oracle (le conteneur {ORACLE} et les étapes 00 à 02 sont nécessaires)\n"
                         f"{r.stdout[-1500:]}{r.stderr}")
    GENERE.mkdir(exist_ok=True)
    fichier = GENERE / "reservations.json"
    with fichier.open("w", encoding="utf-8", newline="\n") as f:
        for l in lignes:
            (id_r, site, id_t, id_p, date_r, places, montant, statut, groupe, categorie, debut,
             libelle) = l.split("|")
            doc = {"_id": int(id_r), "site": site, "id_trajet": int(id_t), "id_passager": int(id_p),
                   "date_reservation": {"$date": date_r + "Z"}, "nb_places": int(places),
                   "montant": float(montant), "statut": statut,
                   "trajet": {"libelle": libelle, "categorie": categorie, "debut": {"$date": debut + "Z"}}}
            if groupe:
                doc["id_groupe"] = groupe
            f.write(json.dumps(doc, ensure_ascii=False) + "\n")
    return fichier, len(lignes)


def mongo():
    debut = time.time()
    demarrer_cluster()
    fichier, n = exporter_reservations()
    # Zones et sharding avant l'import : les morceaux sont créés d'emblée sur le shard de leur site
    docker("cp", str(ICI / "mongo" / "01_preparer.js"), f"{ROUTEUR}:/tmp/01_preparer.js")
    preparation = docker("exec", ROUTEUR, "mongosh", "--quiet", "/tmp/01_preparer.js").stdout
    docker("cp", str(fichier), f"{ROUTEUR}:/tmp/reservations.json")
    imports = []
    for collection in ("reservations", "reservations_hachees"):
        r = docker("exec", ROUTEUR, "mongoimport", "--quiet", "--db", "covoit", "--collection", collection,
                   "--file", "/tmp/reservations.json", "--numInsertionWorkers", "4")
        imports.append(f"mongoimport covoit.{collection} : {n} documents depuis {fichier.name}")
    docker("cp", str(ICI / "mongo" / "02_mesurer.js"), f"{ROUTEUR}:/tmp/02_mesurer.js")
    mesure = docker("exec", ROUTEUR, "mongosh", "--quiet", "/tmp/02_mesurer.js")
    # Panne du shard de Grenoble, puis reprise
    docker("cp", str(ICI / "mongo" / "03_panne.js"), f"{ROUTEUR}:/tmp/03_panne.js")
    docker("stop", SHARDS["Grenoble"])
    panne = docker("exec", ROUTEUR, "mongosh", "--quiet", "--eval", 'var PHASE = "panne"', "--file", "/tmp/03_panne.js",
                   verifier=False)
    docker("start", SHARDS["Grenoble"])
    attendre(SHARDS["Grenoble"], "db.hello().isWritablePrimary")
    reprise = docker("exec", ROUTEUR, "mongosh", "--quiet", "--eval", 'var PHASE = "reprise"', "--file",
                     "/tmp/03_panne.js", verifier=False)
    texte = (f"Cluster : {CFG} (configuration), {', '.join(SHARDS.values())} (un shard par site), {ROUTEUR} (routeur)\n"
             f"Export Oracle : {n} réservations valides\n\n" + preparation + "\n" + "\n".join(imports) + "\n\n"
             + mesure.stdout + mesure.stderr
             + "\n################ 6. Panne d'un shard et reprise\n" + panne.stdout + panne.stderr
             + reprise.stdout + reprise.stderr)
    RESULTATS.mkdir(exist_ok=True)
    (RESULTATS / "mongo.txt").write_text(texte, encoding="utf-8", newline="\n")
    print(f"{'OK   ' if mesure.returncode == 0 else 'ECHEC'} {'mongo':<22} {time.time() - debut:6.1f} s   resultats/mongo.txt",
          flush=True)
    if mesure.returncode:
        print(texte[-2500:])
        raise SystemExit(1)


def lancer(moteur):
    if moteur == "mongo":
        mongo()
    else:
        raise SystemExit(f"Moteur {moteur} : pas encore réalisé (L7)")

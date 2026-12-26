"""Étapes NoSQL, appelées par executer.py (python executer.py mongo).

mongo : L6, une collection MongoDB shardée par site. Un cluster de cinq conteneurs mongo:7 est recréé à chaque
lancement : un serveur de configuration, un shard par site (Rennes, Bordeaux, Grenoble) et un routeur mongos.
Les réservations sont exportées de la base Oracle (conteneur oracle-bdd, étapes 00 à 02 déjà exécutées) : ce sont
les opérations valides, après traitement des défauts par L2.
Sortie : resultats/mongo.txt.

redis : L7, blocage des places pendant le paiement, au pic des départs en vacances. Conteneur redis:8 recréé.
Sortie : resultats/redis.txt.

neo4j : L7, recommandation de trajets (« les passagers qui ont voyagé avec vous partent aussi sur… »).
Conteneur neo4j:5.26-community recréé. Sortie : resultats/neo4j.txt.

Les images redis:8 et neo4j:5.26-community sont celles du kit du cours.
"""
import csv
import json
import pathlib
import random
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
REDIS, IMAGE_REDIS = "covoit-redis", "redis:8"
NEO4J, IMAGE_NEO4J = "covoit-neo4j", "neo4j:5.26-community"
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

# ---------------------------------------------------------------- export Oracle commun à Redis et Neo4j
def oracle_lignes(requete, colonnes):
    """Exécute une requête dans Oracle (compte COVOIT) ; renvoie les lignes découpées sur « | »."""
    texte = ("SET HEADING OFF FEEDBACK OFF PAGESIZE 0 LINESIZE 400 TRIMSPOOL ON\n"
             "ALTER SESSION SET NLS_DATE_FORMAT = 'YYYY-MM-DD\"T\"HH24:MI:SS';\n" + requete + "\nEXIT\n")
    r = subprocess.run(["docker", "exec", "-i", "-e", "NLS_LANG=AMERICAN_AMERICA.AL32UTF8", ORACLE,
                        "sqlplus", "-S", "-L", "covoit/covoit@//localhost:1521/FREEPDB1"],
                       input=texte, capture_output=True, encoding="utf-8")
    lignes = [l.strip().split("|") for l in r.stdout.splitlines() if l.count("|") == colonnes - 1]
    if r.returncode or not lignes:
        raise SystemExit(f"ECHEC export Oracle (conteneur {ORACLE}, étapes 00 à 02 nécessaires)\n{r.stdout[-1500:]}{r.stderr}")
    return lignes


def recreer(nom, *args):
    docker("rm", "-f", nom, verifier=False)
    if docker("network", "inspect", RESEAU, verifier=False).returncode:
        docker("network", "create", RESEAU)
    docker("run", "-d", "--network", RESEAU, "--name", nom, *args)


def ecrire_sortie(moteur, debut, texte, code=0):
    RESULTATS.mkdir(exist_ok=True)
    (RESULTATS / f"{moteur}.txt").write_text(texte, encoding="utf-8", newline="\n")
    print(f"{'OK   ' if code == 0 else 'ECHEC'} {moteur:<22} {time.time() - debut:6.1f} s   resultats/{moteur}.txt",
          flush=True)
    if code:
        print(texte[-2500:])
        raise SystemExit(1)


# ---------------------------------------------------------------- Redis (L7)
def redis_cli(*commandes):
    r = docker("exec", "-i", REDIS, "redis-cli", entree="\n".join(commandes) + "\n")
    return r.stdout.split()


def redis_flux(commandes):
    """Envoi en masse (redis-cli --pipe) ; renvoie la dernière ligne du bilan."""
    r = docker("exec", "-i", REDIS, "redis-cli", "--pipe", entree="\r\n".join(commandes) + "\r\n")
    return r.stdout.strip().splitlines()[-1]


def redis():
    debut = time.time()
    recreer(REDIS, "--memory", "256m", IMAGE_REDIS)
    for _ in range(30):
        if docker("exec", REDIS, "redis-cli", "PING", verifier=False).stdout.strip() == "PONG":
            break
        time.sleep(1)
    out = [f"Conteneur {REDIS} ({IMAGE_REDIS}) recréé"]
    # Trajets de la semaine des départs, avec leurs places libres connues d'Oracle
    trajets = [(int(t), int(c) - int(p)) for t, c, p in oracle_lignes(
        "SELECT id_trajet || '|' || capacite || '|' || places_confirmees FROM trajet\n"
        "WHERE debut >= DATE '2026-07-08' AND debut < DATE '2026-07-15' ORDER BY id_trajet;", 3)]
    minute, pic = oracle_lignes(
        "SELECT * FROM (SELECT TO_CHAR(TRUNC(date_reservation, 'MI'), 'YYYY-MM-DD HH24:MI') || '|' || COUNT(*)\n"
        "FROM reservation WHERE TRUNC(date_reservation) = DATE '2026-07-08'\n"
        "GROUP BY TRUNC(date_reservation, 'MI') ORDER BY COUNT(*) DESC, 1) WHERE ROWNUM = 1;", 2)[0]
    libres = {t: n for t, n in trajets}

    out.append("\n################ 1. Cache des places libres (semaine du 08 au 14/07/2026, chargé depuis Oracle)")
    d = time.time()
    redis_flux([f"SET covoit:libres:{t} {n}" for t, n in trajets])
    out.append(f"  {len(trajets)} trajets chargés en {time.time() - d:.2f} s ; places libres au total : "
               f"{sum(libres.values())}")
    docker("cp", str(ICI / "redis" / "bloquer.lua"), f"{REDIS}:/tmp/bloquer.lua")
    sha = docker("exec", REDIS, "sh", "-c", 'redis-cli SCRIPT LOAD "$(cat /tmp/bloquer.lua)"').stdout.strip()
    out.append(f"  Script bloquer.lua chargé (exécution atomique dans Redis), SHA1 {sha}")

    def bloquer(t, passager, places, duree_ms):
        return f"EVALSHA {sha} 2 covoit:libres:{t} covoit:blocages:{t} {passager} {places} {duree_ms}"

    out.append("\n################ 2. Ruée sur les dernières places : 10 demandes d'une place par trajet, dans le désordre")
    rnd = random.Random(2)
    cibles = [t for t, n in trajets if 1 <= n <= 3][:50]
    demandes = [(t, 100000 + i * 10 + k) for i, t in enumerate(cibles) for k in range(10)]
    rnd.shuffle(demandes)
    reponses = redis_cli(*[bloquer(t, p, 1, 600000) for t, p in demandes])
    acceptees = sum(1 for r in reponses if int(r) >= 0)
    attendu = sum(libres[t] for t in cibles)
    restantes = redis_cli(*[bloquer(t, 0, 0, 1) for t in cibles])
    negatifs = sum(1 for r in restantes if int(r) < 0)
    out.append(f"  {len(demandes)} demandes sur {len(cibles)} trajets qui ont {attendu} places libres")
    out.append(f"  acceptées : {acceptees} ; refusées (complet) : {len(demandes) - acceptees} ; "
               f"trajets en sur-réservation : {negatifs}")

    out.append("\n################ 3. Un blocage non payé rend sa place à l'échéance")
    t = next(t for t, n in trajets if n == 1 and t not in cibles)
    a = redis_cli(bloquer(t, 1, 1, 1500))[0]
    b = redis_cli(bloquer(t, 2, 1, 1500))[0]
    time.sleep(2)
    c = redis_cli(bloquer(t, 2, 1, 600000))[0]
    out.append(f"  trajet {t}, 1 place libre (réponse = places encore libres, -1 = complet)")
    out.append(f"  passager 1 bloque 1,5 s -> {a} ; passager 2 -> {b} ; 2 s plus tard, passager 2 -> {c}")
    out.append(f"  durée de vie restante de la clé de blocage : {redis_cli(f'PTTL covoit:blocages:{t}')[0]} ms "
               "(effacement automatique, aucune tâche de purge)")

    out.append("\n################ 3 bis. Un blocage court ne doit pas effacer un blocage long du même trajet")
    t2 = next(t for t, n in trajets if n == 2 and t not in cibles)
    a = redis_cli(bloquer(t2, 1, 1, 600000))[0]
    b = redis_cli(bloquer(t2, 2, 1, 1000))[0]
    time.sleep(1.5)
    c = redis_cli(bloquer(t2, 3, 1, 600000))[0]
    d = redis_cli(bloquer(t2, 4, 1, 600000))[0]
    out.append(f"  trajet {t2}, 2 places libres : passager 1 bloque 10 min -> {a} ; passager 2 bloque 1 s -> {b}")
    out.append(f"  1,5 s plus tard : passager 3 -> {c} (la place du passager 2 est revenue) ; passager 4 -> {d} "
               f"(le blocage du passager 1 tient toujours)")
    long_tient = c == "0" and d == "-1"
    out.append("\n################ 4. Débit, comparé à la minute la plus chargée de nos données")
    n = 20000
    flux = [bloquer(t, 200000 + i, 1, 1000) for i, (t, _) in enumerate(rnd.choices(trajets, k=n))]
    d = time.time()
    bilan = redis_flux(flux)
    duree = time.time() - d
    debit = f"{n / duree:,.0f}".replace(",", " ")
    out.append(f"  {n} blocages envoyés en flux en {duree:.2f} s, soit {debit} par seconde, client compris ({bilan})")
    out.append(f"  minute la plus chargée du 08/07/2026 ({minute}) : {pic} opérations, soit {int(pic) / 60:.1f} par seconde")
    memoire = docker("exec", REDIS, "redis-cli", "INFO", "memory").stdout.split("used_memory_human:")[1].split()[0]
    out.append(f"  mémoire utilisée par Redis : {memoire}")
    ecrire_sortie("redis", debut, "\n".join(out) + "\n",
                  0 if negatifs == 0 and acceptees == attendu and long_tient else 1)


# ---------------------------------------------------------------- Neo4j (L7)
def cypher(texte, *options):
    return docker("exec", "-i", NEO4J, "cypher-shell", *options, entree=texte).stdout


def neo4j():
    debut = time.time()
    recreer(NEO4J, "--memory", "1600m", "-e", "NEO4J_AUTH=none",
            "-e", "NEO4J_server_memory_heap_initial__size=512m", "-e", "NEO4J_server_memory_heap_max__size=1g",
            "-e", "NEO4J_server_memory_pagecache_size=256m", IMAGE_NEO4J)
    out = [f"Conteneur {NEO4J} ({IMAGE_NEO4J}) recréé"]
    # Export Oracle pendant le démarrage de Neo4j
    GENERE.mkdir(exist_ok=True)
    trajets = oracle_lignes(
        "SELECT t.id_trajet || '|' || t.id_agence || '|' || t.code_categorie || '|' || t.debut || '|' || t.capacite\n"
        "       || '|' || t.places_confirmees FROM trajet t\n"
        "WHERE t.debut >= DATE '2026-07-01'\n"
        "   OR EXISTS (SELECT 1 FROM reservation r WHERE r.id_trajet = t.id_trajet AND r.statut = 'CONFIRMEE')\n"
        "ORDER BY t.id_trajet;", 6)
    reservations = oracle_lignes(
        "SELECT id_passager || '|' || id_trajet || '|' || nb_places FROM reservation WHERE statut = 'CONFIRMEE'\n"
        "ORDER BY id_reservation;", 3)
    for nom, entete, lignes in (("trajets.csv", ["id_trajet", "id_agence", "categorie", "debut", "capacite",
                                                  "places_confirmees"], trajets),
                                ("reservations.csv", ["id_passager", "id_trajet", "nb_places"], reservations)):
        with (GENERE / nom).open("w", encoding="utf-8", newline="") as f:
            w = csv.writer(f, lineterminator="\n")
            w.writerow(entete)
            w.writerows(lignes)
    out.append(f"Export Oracle : {len(trajets)} trajets, {len(reservations)} réservations confirmées (C3)")
    for _ in range(90):
        if docker("exec", NEO4J, "cypher-shell", "RETURN 1;", verifier=False).returncode == 0:
            break
        time.sleep(2)
    else:
        raise SystemExit(f"ECHEC {NEO4J} : Neo4j ne répond pas")
    for nom in ("trajets.csv", "reservations.csv"):
        docker("cp", str(GENERE / nom), f"{NEO4J}:/var/lib/neo4j/import/{nom}")
    cypher((ICI / "neo4j" / "01_schema.cypher").read_text(encoding="utf-8"))
    d = time.time()
    cypher((ICI / "neo4j" / "02_import.cypher").read_text(encoding="utf-8"))
    out.append(f"\n################ 1. Import (02_import.cypher, LOAD CSV) : {time.time() - d:.1f} s")
    out.append(cypher("MATCH (n) RETURN labels(n)[0] AS etiquette, count(*) AS noeuds ORDER BY etiquette;\n"
                      "MATCH ()-[r:A_RESERVE]->() RETURN count(r) AS reservations_confirmees;").strip())

    # Le passager qui a le plus de trajets confirmés
    compte = {}
    for p, _, _ in reservations:
        compte[p] = compte.get(p, 0) + 1
    moi = min(compte, key=lambda k: (-compte[k], int(k)))
    reco = (ICI / "neo4j" / "03_recommandation.cypher").read_text(encoding="utf-8")
    cypher(reco, "--param", f"id=>{moi}")  # première exécution : plan compilé et mis en cache
    out.append(f"\n################ 2. Recommandation pour le passager {moi} ({compte[moi]} trajets confirmés), "
               "seconde exécution")
    out.append(cypher(reco, "--format", "verbose", "--param", f"id=>{moi}").strip())
    out.append("(temps du serveur : lignes « ready to start consuming query after … ms »)")

    out.append("\n################ 3. La même recommandation en SQL dans Oracle (04_reco_oracle.sql)")
    out.append("Chaque mesure suit une première exécution (plan et blocs déjà en cache). Blocs lus = session logical reads.")
    requete = (ICI / "neo4j" / "04_reco_oracle.sql").read_text(encoding="utf-8").replace("&1", moi)
    lus = ("SELECT m.value AS lus FROM v$mystat m JOIN v$statname n ON n.statistic# = m.statistic#\n"
           "WHERE n.name = 'session logical reads';\n")
    mesure = ("COLUMN lus NEW_VALUE avant NOPRINT\n" + lus + "SET TIMING ON\n" + requete + "\nSET TIMING OFF\n"
              "COLUMN lus PRINT\n" + lus.replace("m.value AS lus", "m.value - &avant AS blocs_lus"))
    code = 0

    def sqlplus(texte):
        r = subprocess.run(["docker", "exec", "-i", "-e", "NLS_LANG=AMERICAN_AMERICA.AL32UTF8", ORACLE,
                            "sqlplus", "-S", "-L", "covoit/covoit@//localhost:1521/FREEPDB1"],
                           input="SET LINESIZE 170 PAGESIZE 50 VERIFY OFF\nWHENEVER SQLERROR EXIT FAILURE\n" + texte
                           + "\nEXIT\n", capture_output=True, encoding="utf-8")
        return r.returncode, r.stdout.strip()

    index = "ix_resa_trajet_reco"
    sqlplus(f"BEGIN EXECUTE IMMEDIATE 'DROP INDEX {index}'; EXCEPTION WHEN OTHERS THEN NULL; END;\n/")
    for titre, avant in (("a. Sans index sur RESERVATION.id_trajet (état de la base après L5)", None),
                         (f"b. Avec un index {index} (id_trajet, statut, id_passager)",
                          f"CREATE INDEX {index} ON reservation (id_trajet, statut, id_passager);")):
        if avant:
            c, t = sqlplus(avant)
            code = code or c
        sqlplus(requete)  # première exécution, non mesurée
        c, t = sqlplus(mesure)
        code = code or c
        out.append(f"\n######## {titre}\n{t}")
    c, t = sqlplus(f"DROP INDEX {index};")
    out.append(f"\n(index {index} supprimé après la mesure : il n'appartient pas au modèle)")
    ecrire_sortie("neo4j", debut, "\n".join(out) + "\n", code or c)


def lancer(moteur, conteneur=None):
    global ORACLE
    ORACLE = conteneur or ORACLE
    {"mongo": mongo, "redis": redis, "neo4j": neo4j}[moteur]()

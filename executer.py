"""Lance les scripts du projet dans l'ordre et enregistre chaque sortie dans resultats/.

Usage :
  python executer.py                 toutes les étapes Oracle
  python executer.py 03 04           seulement ces étapes
  python executer.py mongo redis neo4j   étapes NoSQL (un moteur à la fois)
  python executer.py --conteneur NOM ...   autre conteneur Oracle que oracle-bdd
Aucune bibliothèque à installer : Python 3.10+ et Docker suffisent.
"""
import argparse
import pathlib
import subprocess
import sys
import time
import zipfile

RACINE = pathlib.Path(__file__).resolve().parent
RESULTATS = RACINE / "resultats"
CSV = RACINE / "donnees" / "groupe_02"
SERVICE = "//localhost:1521/FREEPDB1"
SYS, COVOIT = "sys/oracle", "covoit/covoit"

# (étape, script, compte)
ETAPES = [
    ("00", "00_comptes", SYS),
    ("01", "01_modele", COVOIT),
    ("02", "02_chargement", COVOIT),
    ("03", "03_controles", COVOIT),
    ("04", "04_requetes", COVOIT),
    ("05", "05_normalisation", COVOIT),
    ("06", "06_fiabilite", COVOIT),
    ("07", "07_concurrence", None),
    ("08", "08_performance", COVOIT),
    ("09", "09_securite", COVOIT),
    ("10", "10_distribution", COVOIT),
    ("11", "11_panne_site", COVOIT),
    ("12", "12_objet_bonus", COVOIT),
]


def docker(*args, entree=None, verifier=True):
    r = subprocess.run(["docker", *args], input=entree, capture_output=True, encoding="utf-8", errors="replace")
    if verifier and r.returncode:
        raise SystemExit(f"ECHEC docker {' '.join(args[:3])}...\n{r.stdout}\n{r.stderr}")
    return r


def commande_sql(conteneur, compte, script):
    connexion = f"{compte}@{SERVICE}" + (" as sysdba" if compte == SYS else "")
    return ["docker", "exec", "-i", "-w", "/opt/covoit/sql", "-e", "NLS_LANG=AMERICAN_AMERICA.AL32UTF8",
            conteneur, "sqlplus", "-S", "-L", connexion, f"@{script}.sql"]


def ecrire(nom, texte):
    RESULTATS.mkdir(exist_ok=True)
    (RESULTATS / f"{nom}.txt").write_text(texte, encoding="utf-8", newline="\n")


def fin(nom, debut, code, texte):
    print(f"{'OK   ' if code == 0 else 'ECHEC'} {nom:<22} {time.time() - debut:6.1f} s   resultats/{nom}.txt", flush=True)
    if code:
        print(texte[-2500:])
        raise SystemExit(1)


def extraire_csv():
    if not (CSV / "reservations.csv").exists():
        with zipfile.ZipFile(RACINE / "donnees" / "donnees_groupe_02.zip") as z:
            z.extractall(RACINE / "donnees")


def preparer_oracle(conteneur):
    extraire_csv()
    docker("exec", "-u", "root", conteneur, "mkdir", "-p", "/opt/covoit/donnees", "/opt/covoit/sql")
    docker("cp", f"{RACINE / 'sql'}/.", f"{conteneur}:/opt/covoit/sql")
    docker("cp", f"{CSV}/.", f"{conteneur}:/opt/covoit/donnees")
    docker("exec", "-u", "root", conteneur, "chmod", "-R", "a+rX", "/opt/covoit")


def concurrence(conteneur):
    """Deux vraies sessions simultanées, pour la version fautive puis la version corrigée."""
    commande = commande_sql(conteneur, COVOIT, "07_concurrence")

    def seq(etape, argument="-"):
        r = subprocess.run(commande + [etape, argument],
                           capture_output=True, encoding="utf-8")
        return r.returncode, r.stdout + r.stderr

    code, texte = seq("init")
    if code:
        return code, texte
    for scenario, titre in (("fautive", "SANS VERROU"), ("corrigee", "SELECT ... FOR UPDATE")):
        sessions = []
        for nom in ("A", "B"):
            sessions.append((nom, subprocess.Popen(commande + [scenario, nom], encoding="utf-8",
                                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT)))
            time.sleep(1.5)
        for nom, p in sessions:
            sortie = p.communicate()[0]
            code = code or p.returncode
            texte += f"\n######## {titre} · session {nom}\n{sortie}"
        c, t = seq("bilan", scenario)
        code, texte = code or c, texte + f"\n######## BILAN {titre}\n{t}"
        if code:
            break
    c, t = seq("nettoyage")
    return code or c, texte + "\n######## NETTOYAGE\n" + t


def oracle(conteneur, choisies):
    preparer_oracle(conteneur)
    for num, script, compte in ETAPES:
        if choisies and num not in choisies:
            continue
        debut = time.time()
        if compte is None:
            code, texte = concurrence(conteneur)
        else:
            r = subprocess.run(commande_sql(conteneur, compte, script), capture_output=True, encoding="utf-8")
            code, texte = r.returncode, r.stdout + r.stderr
        ecrire(script, texte)
        fin(script, debut, code, texte)


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("etapes", nargs="*")
    p.add_argument("--conteneur", default="oracle-bdd")
    a = p.parse_args()
    nosql = [e for e in a.etapes if e in ("mongo", "redis", "neo4j")]
    sql = [e for e in a.etapes if e not in nosql]
    inconnues = set(sql) - {e[0] for e in ETAPES}
    if inconnues:
        raise SystemExit(f"Étape inconnue : {', '.join(sorted(inconnues))}")
    if sql or not nosql:
        oracle(a.conteneur, sql)
    if nosql:
        sys.path.insert(0, str(RACINE / "nosql"))
        import lancer_nosql
        for moteur in nosql:
            lancer_nosql.lancer(moteur, a.conteneur)


if __name__ == "__main__":
    main()

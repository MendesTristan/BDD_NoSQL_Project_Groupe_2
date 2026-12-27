"""Recalcul indépendant du L7 sur le ZIP du groupe 02, sans serveur ni dépendance."""
import csv
from collections import Counter, defaultdict
from io import TextIOWrapper
from pathlib import Path
from zipfile import ZipFile

RACINE = Path(__file__).resolve().parents[1]
DATE = "2026-07-08"
MOI = 4822


def lignes(archive, nom):
    with archive.open(f"groupe_02/{nom}.csv") as fichier:
        yield from csv.DictReader(TextIOWrapper(fichier, encoding="utf-8", newline=""))


def verifier(nom, calcul, attendu):
    if calcul != attendu:
        raise SystemExit(f"ÉCHEC {nom} : calcul {calcul}, référence {attendu}")
    print(f"OK {nom} : {calcul}")


def main():
    emails, alias = {}, {}
    passagers = defaultdict(set)
    voyages = defaultdict(set)
    places = Counter()
    confirmations = 0
    with ZipFile(RACINE / "donnees/donnees_groupe_02.zip") as archive:
        for p in lignes(archive, "passagers"):
            ident = int(p["id_passager"])
            cle = "".join(p["email"].lower().split()) or ident
            alias[ident] = cle
            emails[cle] = min(ident, emails.get(cle, ident))
        trajets, capacite = {}, {}
        for t in lignes(archive, "trajets"):
            ident = int(t["id_trajet"])
            trajets[ident] = (t["debut"], t["id_agence"], t["categorie"])
            capacite[ident] = int(t["capacite"])
        for r in lignes(archive, "reservations"):
            t = int(r["id_trajet"])
            if (r["statut"] != "CONFIRMEE" or t not in trajets or float(r["montant"]) < 0
                    or r["date_reservation"] > trajets[t][0]):
                continue
            p = emails[alias[int(r["id_passager"])]]
            confirmations += 1
            passagers[t].add(p)
            voyages[p].add(t)
            places[t] += int(r["nb_places"])

    verifier("C3", confirmations, 253941)
    libres = {t: capacite[t] - places[t] for t in trajets}
    semaine = [libres[t] for t in sorted(trajets) if DATE <= trajets[t][0] < "2026-07-15"]
    verifier("Redis (trajets, places)", (len(semaine), sum(semaine)), (3360, 5332))
    cibles = [n for n in semaine if 1 <= n <= 3][:50]
    verifier("Ruée théorique (acceptées, refusées)", (sum(cibles), 10*len(cibles)-sum(cibles)), (90, 410))
    verifier("Neo4j (trajets, passagers)",
             (sum(d >= "2026-07-01" or t in places for t, (d, _, _) in trajets.items()), len(voyages)),
             (244779, 20269))

    def classer(historique):
        commun = Counter(p for t in historique for p in passagers[t] if p != MOI)
        affinite = Counter(trajets[t][1:] for t in historique)
        scores = Counter()
        for p, poids in commun.items():
            for t in voyages[p] - voyages[MOI]:
                if trajets[t][0] >= DATE and libres[t] > 0:
                    scores[t] += poids
        ordre = sorted(scores, key=lambda t: (-scores[t], -affinite[trajets[t][1:]], trajets[t][0], t))
        return [(t, libres[t], scores[t], affinite[trajets[t][1:]]) for t in ordre[:5]]

    passes = {t for t in voyages[MOI] if trajets[t][0] < DATE}
    print(f"Passager {MOI} : {len(passes)} départs avant le {DATE} sur {len(voyages[MOI])}.")
    verifier("Départs passés (passager 4822)", len(passes), 25)
    # L'historique (trajets partagés et affinité) ne compte que les départs passés, comme les deux requêtes.
    top = classer(passes)
    sortie = (RACINE / "resultats/neo4j.txt").read_text(encoding="utf-8")
    # Les trois tableaux de la sortie ont les mêmes colonnes, avec ou sans barres.
    lignes_top = []
    for ligne in sortie.splitlines():
        champs = ligne.replace("|", " ").split()
        if len(champs) >= 8 and champs[0].isdigit() and "2026-" in champs[3]:
            lignes_top.append(tuple(int(champs[i]) for i in (0, -4, -2, -1)))
    verifier("Nombre de lignes des trois classements", len(lignes_top), 15)
    for i, moteur in enumerate(("Neo4j", "Oracle", "Oracle avec index")):
        verifier(moteur + " (trajet, libres, score, affinité)", top, lignes_top[5*i:5*i+5])
    # Pour mémoire : en comptant aussi les 6 départs à venir (première version), deux propositions changeaient.
    verifier("Première version (31 trajets, départs à venir compris)", [t for t, *_ in classer(voyages[MOI])],
             [169222, 31839, 24042, 231476, 178249])

if __name__ == "__main__":
    main()

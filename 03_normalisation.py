"""L3 : produit le fichier des opérations « à plat » (réservation, passager et trajet) depuis donnees_groupe_02.zip."""
import argparse
import csv
import io
from collections import Counter
from decimal import Decimal
from pathlib import Path
from zipfile import ZipFile

DONNEES = Path(__file__).resolve().parent / "donnees"
SORTIE = DONNEES / "groupe_02" / "operations_a_plat.csv"


def lignes(archive, nom):
    with archive.open(f"groupe_02/{nom}.csv") as fichier:
        yield from csv.DictReader(io.TextIOWrapper(fichier, encoding="utf-8-sig", newline=""))


def indexer(archive, nom):
    cle = f"id_{nom[:-1]}"
    index = {}
    for ligne in lignes(archive, nom):
        identifiant = ligne[cle]
        if identifiant in index:
            raise ValueError(f"{nom} : identifiant répété {identifiant}")
        index[identifiant] = ligne
    return index


def fusionner(passagers, agences):
    emails = {}
    personnes = {}
    for identifiant in sorted(passagers, key=int):
        p = passagers[identifiant]
        if p["ville"] != agences[p["id_agence"]]["ville"]:
            raise ValueError(f"Ville incohérente pour le passager {identifiant}")
        email = "".join(p["email"].split()).lower()
        p["email"] = email
        personnes[identifiant] = emails.setdefault(email, p) if email else p
    return personnes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sortie", type=Path, default=SORTIE)
    destination = parser.parse_args().sortie
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporaire = destination.with_suffix(".tmp")
    with ZipFile(DONNEES / "donnees_groupe_02.zip") as archive:
        agences = indexer(archive, "agences")
        personnes = fusionner(indexer(archive, "passagers"), agences)
        trajets = indexer(archive, "trajets")
        champs = [
            "id_reservation", "date_reservation", "nb_places", "montant", "statut", "id_groupe",
            "id_passager", "nom", "prenom", "email", "telephone", "date_inscription",
            "id_site_passager", "ville_passager", "id_trajet", "libelle", "categorie",
            "id_site_trajet", "ville_trajet", "debut", "duree_minutes", "capacite", "prix_unitaire",
        ]
        rejets = Counter()
        groupes = {}
        places = Counter()
        ids = set()
        valides = 0
        with temporaire.open("w", encoding="utf-8", newline="") as fichier:
            sortie = csv.DictWriter(fichier, fieldnames=champs, extrasaction="ignore")
            sortie.writeheader()
            for r in lignes(archive, "reservations"):
                identifiant = r["id_reservation"]
                if identifiant in ids:
                    raise ValueError(f"Réservation répétée {identifiant}")
                ids.add(identifiant)
                t = trajets.get(r["id_trajet"])
                if t is None:
                    rejets["TRAJET_INEXISTANT"] += 1
                    continue
                if Decimal(r["montant"]) < 0:
                    rejets["MONTANT_NEGATIF"] += 1
                    continue
                # Les deux horodatages du fichier sont au format AAAA-MM-JJ HH:MM:SS.
                if r["date_reservation"] > t["debut"]:
                    rejets["DATE_APRES_DEPART"] += 1
                    continue
                p = personnes[r["id_passager"]]
                groupe = r["id_groupe"]
                if groupe and groupes.setdefault(groupe, p["id_passager"]) != p["id_passager"]:
                    raise ValueError(f"Plusieurs passagers pour le groupe {groupe}")
                if r["statut"] == "CONFIRMEE":
                    places[t["id_trajet"]] += int(r["nb_places"])
                sortie.writerow({
                    **r, **p, **t,
                    "id_site_passager": p["id_agence"], "ville_passager": p["ville"],
                    "id_site_trajet": t["id_agence"], "ville_trajet": agences[t["id_agence"]]["ville"],
                })
                valides += 1
    temporaire.replace(destination)
    print("Personnes distinctes", len({p["id_passager"] for p in personnes.values()}))
    print("Réservations valides", valides, "Rejets", dict(rejets))
    print("Groupes", len(groupes), "Places confirmées", sum(places.values()))
    print("Trajets en sur-réservation", sum(n > int(trajets[k]["capacite"]) for k, n in places.items()))
    print(destination)


if __name__ == "__main__":
    main()

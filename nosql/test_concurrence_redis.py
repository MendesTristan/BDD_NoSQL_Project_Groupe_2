"""L7 : faire concourir 16 clients pour une place dans un Redis jetable."""
import subprocess
from pathlib import Path
from uuid import uuid4


def docker(*args, entree=None):
    return subprocess.run(["docker", *args], input=entree, text=True, encoding="utf-8",
                          stdout=subprocess.PIPE, check=True).stdout.strip()


def main():
    lua = Path(__file__).with_name("redis").joinpath("bloquer.lua").read_text(encoding="utf-8")
    nom = "l7-concurrence-" + uuid4().hex[:12]
    docker("run", "-d", "--rm", "--network", "none", "--name", nom, "redis:8",
           "redis-server", "--save", "", "--appendonly", "no")
    try:
        docker("exec", nom, "sh", "-ec",
               'for i in $(seq 1 50); do redis-cli ping | grep -q PONG && exit 0; sleep 0.1; done; exit 1')
        sha = docker("exec", "-i", nom, "redis-cli", "-x", "SCRIPT", "LOAD", entree=lua)
        # Chaque processus se signale puis attend le même fichier de départ.
        resultat = docker("exec", nom, "sh", "-ec", """
            redis-cli SET covoit:libres:5456 1 >/dev/null
            for i in $(seq 1 16); do
                (
                    touch /tmp/pret-$i
                    until test -f /tmp/depart; do sleep 0.01; done
                    redis-cli --raw EVALSHA "$1" 2 covoit:libres:5456 covoit:blocages:5456 "$i" 1 60000
                ) > /tmp/reponse-$i &
            done
            for n in $(seq 1 100); do
                test "$(ls /tmp/pret-* | wc -l)" -eq 16 && break
                sleep 0.05
            done
            test "$(ls /tmp/pret-* | wc -l)" -eq 16
            touch /tmp/depart
            wait
            cat /tmp/reponse-*
            redis-cli ZCARD covoit:blocages:5456
        """, "test", sha)
        *reponses, actifs = resultat.splitlines()
        if sorted(reponses) != ["-1"] * 15 + ["0"] or actifs != "1":
            raise SystemExit(f"ÉCHEC : réponses {reponses}, blocages actifs {actifs}")
        print("OK Redis : 16 clients, 1 place, 1 acceptation, 15 refus, 1 blocage actif.")
    finally:
        docker("rm", "-f", nom)


if __name__ == "__main__":
    main()

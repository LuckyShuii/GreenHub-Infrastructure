# Plan de Reprise d'Activité (DRP) — GREENER

> ⚠️ **À tester quand on aura un VPS.** Ce plan a été rédigé alors que l'équipe n'avait plus
> de VPS. Les commandes ont été relues, mais **aucune n'a été exécutée** sur un serveur, et
> les durées du §2 sont des **estimations**. Le premier exercice à blanc (§9) sert à le
> valider et à remplacer ces estimations par des mesures (SCRUM-82).

| | |
|---|---|
| Ticket | SCRUM-81 (epic SCRUM-54 « Backups & DRP ») |
| Responsable | Lucas Boillot (`LBT`), Lead DevOps |
| Suppléante | Oriane Corral (`OCL`), DevOps Cloud |
| Source de vérité | ce fichier, dans le dépôt `GreenHub-Infrastructure` (pas encore publié sur Notion) |
| Dernière revue | 2026-12-18 |

Ce document dit **quoi faire, dans quel ordre et qui le fait** quand la plateforme tombe. Il
s'appuie sur les rôles Ansible, mais il n'en est pas un. Le « pourquoi » technique des
sauvegardes est dans [`roles/backups/README.md`](../../roles/backups/README.md). Celui du pare-feu
et du VPN est dans [`firewall.md`](../firewall.md) et [`vpn.md`](../vpn.md).

---

## 1. Objectifs

| Indicateur | Cible | D'où vient le chiffre |
|---|---|---|
| **RTO** (durée maximale d'interruption) | **< 2 h** pour l'API et ses données | budget du §2, à mesurer (SCRUM-82) |
| **RPO** (perte de données maximale) | **≈ 3 h** (pire cas ≈ 3 h 20) | un dump toutes les 3 h, copié sur Drive 20 min après |

**Le RPO se compte sur la copie hors VPS.** Si le VPS est perdu, les dumps locaux sont perdus
avec lui. Il ne reste que ce que la synchronisation a déjà copié sur Google Drive. Pire cas :
le sinistre arrive juste avant la synchro de 03:20. Le dernier dump hors VPS est alors celui de
00:00, soit ≈ 3 h 20 de données perdues.

**Hors du RTO de 2 h, assumé :**

- **Le service IA (scan).** Il faut recopier à la main son jeu d'images de référence et les
  poids du modèle, puis attendre la ré-indexation au démarrage (plusieurs dizaines de
  minutes, voir §6.1 étape 8). L'application reste utilisable sans le scan. À valider avec
  le PO (`ARE`).
- **L'historique d'observabilité** (logs Loki, métriques Prometheus) : il est perdu avec le
  VPS. Les tableaux de bord, eux, se reconstruisent depuis le dépôt.

## 2. Budget du RTO — perte totale du VPS

Durées **estimées**. Remplacer chaque ligne par la mesure du premier exercice.

| Étape | Estimé | Mesuré |
|---|---|---|
| Déclarer le sinistre, réunir l'équipe (§5) | 10 min | — |
| Commander un VPS Ubuntu 24.04 et récupérer son IP | 15 min | — |
| Mettre à jour le DNS (propagation selon le TTL) | 5 min + TTL | — |
| `site.yml` complet sur le VPS neuf (bootstrap) | 30 min | — |
| Restaurer le dernier dump depuis Drive | 10 min | — |
| Vérifications, réactivation des backups | 15 min | — |
| **Total** | **≈ 1 h 25 + TTL DNS** | — |

> Le TTL DNS peut faire sauter le budget à lui seul. Garder un TTL court (≤ 300 s) sur
> `api.`, `greenhub.` et `deploy.lucasboillot.fr`.

## 3. Rôles et contacts

| Rôle | Qui | Ce qu'il fait pendant un sinistre |
|---|---|---|
| **Responsable d'incident** | Lucas Boillot (`LBT`) | décide, exécute le runbook, tient le chronomètre |
| **Suppléante** | Oriane Corral (`OCL`) | prend la main si `LBT` est injoignable ; a les mêmes accès (§4) |
| **Validation fonctionnelle** | Emi Couy (`ECY`), QA | valide l'application avant de déclarer la reprise |
| **Backend / migrations** | Max Loris (`MLR`), Joan Guillard (`JGD`) | vérifie que les migrations Alembic sont passées et que les données sont cohérentes |
| **Service IA** | Houssem Jeguirim (`HJM`) | seul à pouvoir valider le service IA ; fournit le jeu d'images (§6.1 étape 8) |
| **Communication** | Antoine Ribeyre (`ARE`), PO | prévient les utilisateurs et l'équipe pédagogique |

| Canal | Usage |
|---|---|
| Teams, canal de l'équipe | déclaration du sinistre et coordination |
| Discord `#alerting` | alertes automatiques (Grafana, UptimeRobot), annonces de déploiement |
| Espace client de l'hébergeur | console KVM, mode rescue, commande d'un VPS. **À faire quand on aura un serveur :** hébergeur, n° de contrat, URL de l'espace client, titulaire du compte |
| Registrar DNS de `lucasboillot.fr` | enregistrements A. **À faire quand on aura un serveur :** registrar et titulaire |

## 4. Le kit de reprise (hors du VPS)

Tout ce qui suit doit être disponible **sans le VPS** et **sans le dépôt**. Un secret qui n'existe
qu'à un seul endroit sera perdu le jour où cet endroit le sera.

| Élément | Où il est | Qui y a accès |
|---|---|---|
| Dépôt `GreenHub-Infrastructure` | GitHub, plus un clone sur chaque poste admin | `LBT`, `OCL` |
| **Passphrase ansible-vault** (prod) | `~/.config/greener/vault_pass` sur les postes admin **et** une copie dans le gestionnaire de mots de passe personnel de `LBT` et de `OCL` | `LBT`, `OCL` |
| **Passphrase GPG des dumps** | dans le vault (`vault_backup_gpg_passphrase`) **et** une copie à part, à côté de la passphrase vault | `LBT`, `OCL` |
| **Mot de passe du compte break-glass** | gestionnaire de mots de passe de `LBT` et de `OCL`, jamais dans le dépôt ni dans un ticket | `LBT`, `OCL` |
| Compte Google qui porte le Drive des backups | gestionnaire de mots de passe | `LBT` |
| Comptes hébergeur, registrar, Docker Hub, UptimeRobot | gestionnaire de mots de passe | `LBT`, `OCL` |

> **La passphrase GPG est la clé de toutes les sauvegardes.** Le dépôt et la passphrase vault
> perdus ensemble rendent illisibles tous les dumps, locaux comme sur Drive. C'est pour ça que
> le ticket exige une copie stockée à part.

### Le compte break-glass

Tous les comptes de `users.yml` se connectent par clé SSH, sans mot de passe. Depuis la
console KVM de l'hébergeur, qui ne passe pas par SSH, personne ne pourrait donc se connecter.
Le compte `breakglass` sert à ça, et seulement à ça :

- **un mot de passe local**, déployé par le rôle `common` à partir d'un hash stocké dans le
  vault (`vault_breakglass_password_hash`) ;
- **`sudo` derrière ce même mot de passe**, jamais sans mot de passe ;
- **refusé par sshd** (`DenyUsers`, dans `/etc/ssh/sshd_config.d/00-breakglass-deny.conf`) :
  le compte ne marche qu'en console, et le mot de passe n'ouvre aucune porte à distance.

Le mettre en place (une fois par environnement) :

```bash
make breakglass-password ENV=production              # demande le mot de passe (ou en génère un)
                                                     # et n'écrit que son hash dans le vault
make deploy ENV=production ARGS="--tags breakglass"  # sur le serveur
```

Le script ([`scripts/breakglass-password.sh`](../../scripts/breakglass-password.sh)) hache le
mot de passe sur le poste, en SHA-512, puis écrit le hash dans le vault sous
`vault_breakglass_password_hash`. Le mot de passe en clair ne touche jamais le disque. Si on
laisse la saisie vide, il génère un mot de passe aléatoire et l'affiche **une seule fois** :
il faut alors le ranger tout de suite dans le gestionnaire de mots de passe de `LBT` et de
`OCL`. Le vault modifié se commite par une PR, comme tout le reste.

Tant que le hash n'est pas dans le vault, le rôle n'installe pas le compte et affiche un
avertissement à chaque déploiement.

**Après chaque utilisation :** prévenir le canal Teams, puis changer le mot de passe
(`make breakglass-password`, puis replay du tag `breakglass`). Un mot de passe tapé dans une console
pendant un incident doit être considéré comme exposé.

## 5. Déclarer un sinistre

1. **Démarrer le chronomètre.** L'heure de début sert à mesurer le RTO réel.
2. Prévenir le canal Teams : ce qui ne marche pas, depuis quand, qui prend l'incident.
3. Identifier le scénario (§6). En cas de doute entre « VPS perdu » et « accès perdu »,
   commencer par §6.3 : si le VPS répond encore en console, on ne reconstruit pas.
4. Tenir un journal horodaté (heures, commandes, décisions) dans le fil Teams. Il servira au
   retour d'expérience (§9).

## 6. Scénarios

### 6.1 Perte du VPS

Le VPS est détruit, irrécupérable, ou l'hébergeur ne le rend pas. On en reconstruit un neuf à
partir du dépôt, et on y restaure le dernier dump de Drive.

**Ce qui revient tout seul :** comptes système, pare-feu, VPN, Caddy et ses certificats, stack
Docker, monitoring, timers de backup. Tout est dans `site.yml`.

**Ce qui ne revient pas tout seul :**

| Élément | Pourquoi | Que faire |
|---|---|---|
| Base PostgreSQL | elle est dans un volume Docker du VPS | restaurer un dump (étape 6) |
| CA OpenVPN | elle n'existe que sur le VPS ([`roles/openvpn/README.md`](../../roles/openvpn/README.md)) | une nouvelle CA est créée : **tous les profils `.ovpn` sont à redistribuer** (étape 5) |
| Jeu d'images IA et poids du modèle | ils sont copiés à la main dans `/opt/greener/image_dir` et `/opt/greener/models`, et ne sont pas sauvegardés | les recopier (étape 8) |
| Version des images déployées | `/opt/greener/deployed-versions.yml` est perdu avec le VPS | reprendre le dernier SHA annoncé dans Discord ou dans les logs GitHub Actions |

**Étapes :**

1. **Commander un VPS** Ubuntu 24.04 LTS dans l'espace client de l'hébergeur. Noter son IP
   publique (`<IP>` dans la suite).

2. **Pointer le DNS vers `<IP>`** : `api.`, `greenhub.` et `deploy.lucasboillot.fr`. Il faut
   le faire avant le playbook, sinon Caddy ne peut pas obtenir ses certificats ACME.

3. **Mettre à jour le dépôt** (PR, même en urgence ; la revue peut avoir lieu après) :
   `openvpn_remote_host: "<IP>"` dans `inventories/production/group_vars/all/vars.yml`.

4. **Provisionner le VPS neuf.** Sur un VPS neuf, il n'y a encore ni VPN ni comptes
   nominatifs. Il faut donc passer par l'IP publique et le compte de l'image, et garder SSH
   ouvert le temps du bootstrap. Les backups restent désactivés jusqu'à la restauration
   (voir l'encadré ci-dessous) :

   ```bash
   make deploy ENV=production BOOTSTRAP=1 ARGS="-e ansible_host=<IP> \
     -e firewall_ssh_vpn_only=false -e app_stack_enabled=true \
     -e backups_enabled=false -e backups_sync_enabled=false"
   ```

   Pour épingler les images sur le dernier build connu, ajouter
   `-e app_stack_backend_version=<sha> -e app_stack_ai_version=<sha>`.

   > ⚠️ **Ne pas laisser les backups tourner avant la restauration.** Le timer fait un dump
   > dès son activation, et la synchro le copie sur Drive. Ce serait le dump d'une base vide,
   > et il deviendrait « le plus récent » sur Drive. `backups_enabled=false` et
   > `backups_sync_enabled=false` déploient les scripts sans démarrer les timers.

5. **Récupérer les nouveaux profils VPN**, puis repasser SSH en VPN seul :

   ```bash
   make vpn-profiles ENV=production   # nouvelle CA : tous les profils ont changé
   ```

   Redistribuer les `.ovpn` comme le décrit [`vpn.md`](../vpn.md) §1 : de la main à la main, ou
   par un canal chiffré à destinataire unique. Puis, **VPN allumé**, rejouer sans les
   surcharges de l'étape 4 : l'inventaire pointe déjà sur `10.8.0.1`, et le pare-feu referme
   le SSH public tout seul ([`firewall.md`](../firewall.md) §3).

6. **Restaurer le dernier dump.** La procédure outillée et testée est livrée par **SCRUM-80**
   (test de restauration, `OCL`). Tant qu'elle n'est pas fusionnée, voici la procédure
   manuelle, à lancer **sur le VPS** :

   ```bash
   # 6a. Choisir le dump : le plus récent AVANT le sinistre (horodatage dans le nom).
   sudo rclone --config /etc/greener/rclone.conf lsl gdrive:Greener/Backups/postgres | sort -k2,3 | tail
   DUMP=greener_AAAAMMJJ_HHMMSS.sql.gz.gpg

   # 6b. Le rapatrier.
   sudo rclone --config /etc/greener/rclone.conf copy \
     "gdrive:Greener/Backups/postgres/$DUMP" /var/backups/db-postgres/greener/

   # 6c. Couper ce qui écrit dans la base.
   cd /opt/greener
   sudo docker compose stop gateway backend

   # 6d. Repartir d'une base vide : les migrations du premier démarrage ont créé un schéma
   #     qui entrerait en conflit avec celui du dump.
   sudo docker compose exec -T postgres sh -c \
     'dropdb -U "$POSTGRES_USER" --force "$POSTGRES_DB" && createdb -U "$POSTGRES_USER" "$POSTGRES_DB"'

   # 6e. Déchiffrer, décompresser et rejouer, en s'arrêtant à la première erreur.
   sudo bash -c 'set -euo pipefail
     GNUPGHOME=/var/lib/greener-backup/gnupg gpg --batch --quiet --pinentry-mode loopback \
       --passphrase-file /etc/greener/backup_gpg_pass \
       --decrypt "/var/backups/db-postgres/greener/'"$DUMP"'" \
     | gunzip \
     | docker compose -f /opt/greener/docker-compose.yml exec -T postgres \
         sh -c "psql -v ON_ERROR_STOP=1 --single-transaction -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\""'

   # 6f. Relancer. Alembic applique au démarrage les migrations plus récentes que le dump.
   sudo docker compose start backend gateway
   ```

7. **Vérifier**, puis **réactiver les backups** :

   ```bash
   curl -fsS https://api.lucasboillot.fr/health/db   # attendu : 200 et "reachable"
   make deploy ENV=production                         # timers de backup réactivés
   sudo systemctl start greener-db-backup             # premier dump de la base restaurée
   sudo systemctl start greener-db-sync               # et sa copie sur Drive
   ```

   Les monitors UptimeRobot doivent repasser au vert, et l'alerte `greener-backup-stale` doit
   se résoudre. `ECY` valide les parcours principaux, `MLR` ou `JGD` valident les données.
   **Arrêter le chronomètre** quand `ECY` valide : c'est le RTO mesuré.

8. **Service IA** (hors RTO, avec `HJM`) : recopier le jeu d'images et les poids du modèle
   ([`roles/app_stack/README.md`](../../roles/app_stack/README.md), sections *image_dir* et
   *embedding-model weights*), puis attendre la fin de l'indexation au démarrage du conteneur
   `ai`.

9. **Rétablir l'accès des équipes** : distribuer les profils VPN. Grafana repart vide : seul
   l'historique est perdu, pas la configuration.

### 6.2 Corruption ou suppression de données

Le VPS tourne, mais la base contient des données fausses ou manquantes : migration ratée,
`DELETE` sans `WHERE`, bug applicatif…

1. **Couper les écritures** pour que les dégâts ne s'étendent pas :
   `cd /opt/greener && sudo docker compose stop gateway backend`. En blue-green
   ([`docs/blue-green.md`](../blue-green.md)), ces services sont dans le dossier de la couleur
   live (`greener-switch-color status`) : `cd /opt/greener/<couleur>` ; arrêter aussi l'autre
   couleur si elle tourne encore.
2. **Faire un dump de l'état actuel avant toute chose** : `sudo systemctl start
   greener-db-backup`. On ne restaure jamais par-dessus la seule copie de l'état présent.
3. **Dater le début de la corruption** (logs Loki, déploiement suspect dans Discord). Choisir le
   dernier dump **antérieur** à cette date :
   - moins de 7 jours : il est en local, dans `/var/backups/db-postgres/greener/` ;
   - entre 7 et 30 jours : il est sur Drive, à rapatrier comme au §6.1 étape 6b ;
   - plus de 30 jours : il n'existe plus.
4. **Restaurer** comme au §6.1, étapes 6d à 6f.
5. **Variante, perte partielle** : si seules quelques lignes ont disparu, restaurer dans une
   base à part (`createdb … greener_recovery`, puis le 6e avec `-d greener_recovery`), et
   recopier seulement ce qui manque, avec `MLR` ou `JGD`. Supprimer cette base ensuite.
6. Prévenir le PO : tout ce qui a été écrit entre le dump et l'incident est perdu (jusqu'à
   3 h).

### 6.3 Accès admin cassé

Le VPS tourne, mais plus personne ne peut s'y connecter : VPN en panne, sshd mal configuré,
pare-feu trop fermé. **Personne ne passe par SSH ici** : tout passe par la console de
l'hébergeur.

**Cas A — le système démarre (console KVM) :**

1. Espace client de l'hébergeur → **console KVM**.
2. Se connecter avec le compte **`breakglass`** (§4).
3. Diagnostiquer :

   ```bash
   sudo systemctl status openvpn-server@greener ssh
   sudo journalctl -u openvpn-server@greener -u ssh -n 100
   sudo ufw status verbose
   ```

4. Rouvrir un accès temporaire si nécessaire : `sudo ufw allow 22/tcp`
   ([`firewall.md`](../firewall.md) §4).
5. **Corriger dans le dépôt** (PR), puis rejouer. Le rôle `firewall` supprime de lui-même la
   règle temporaire. Aucun correctif ne reste fait à la main sur le serveur.
6. Changer le mot de passe break-glass (§4).

**Cas B — le système ne démarre plus (mode rescue) :**

1. Espace client → redémarrer en **mode rescue** (l'hébergeur démarre un système à part et
   donne ses identifiants).
2. Monter le disque du VPS :

   ```bash
   lsblk                         # repérer la partition racine, par ex. /dev/sda1
   mount /dev/sda1 /mnt
   ```

3. Selon la cause :
   - **disque plein** (cause fréquente d'un démarrage raté) : appliquer le §6.4 sur `/mnt` ;
   - **configuration cassée** (`/mnt/etc/fstab`, `/mnt/etc/ssh/…`) : la corriger, puis
     reporter la correction dans le dépôt ;
   - **système irrécupérable** : **sauver les données avant tout** (copier
     `/mnt/var/backups/db-postgres/greener/` hors du VPS, avec `scp` vers un poste admin),
     puis passer au §6.1.
4. Redémarrer normalement depuis l'espace client.

### 6.4 Disque saturé

Les alertes `greener-disk-low` (85 %) et `greener-disk-predict` préviennent avant. À 100 %,
PostgreSQL ne peut plus écrire, et les dumps échouent sur leur seuil de taille.

1. **Diagnostiquer :**

   ```bash
   df -h /
   sudo du -xh / --max-depth=2 2>/dev/null | sort -h | tail -20
   sudo docker system df
   ```

2. **Libérer de la place sans risque**, dans cet ordre :

   ```bash
   sudo systemctl start greener-docker-prune   # images orphelines et cache de build (prudent)
   sudo journalctl --vacuum-size=500M          # journal systemd
   ```

   Une image IA orpheline pèse environ 12 Go : c'est le gain le plus probable.

3. **Ne jamais toucher :** le volume `pg_data`, le dernier dump de
   `/var/backups/db-postgres/greener/`, et `docker system prune -a --volumes` (il supprime les
   volumes, donc la base).
4. Si PostgreSQL s'est arrêté : `cd /opt/greener && sudo docker compose up -d postgres`, puis
   lire ses logs (`docker compose logs postgres`) avant de relancer le backend.
5. **Corriger la cause par une PR** : rétention des dumps, rétention de Loki, ou disque plus
   grand. Ne pas se contenter du nettoyage.

## 7. Après la reprise

- [ ] Annoncer la fin de l'incident (Teams, et le PO vers les utilisateurs).
- [ ] Noter le **RTO réel** et le **RPO réel** dans le journal du §9.
- [ ] Changer le mot de passe break-glass s'il a servi.
- [ ] Ouvrir un ticket Jira pour chaque écart constaté avec ce document, et le corriger par
  une PR.

## 8. Ce que ce plan ne couvre pas (encore)

- **Perte de l'hébergeur entier** (compte fermé, panne régionale) : même procédure qu'au
  §6.1 chez un autre hébergeur, à condition d'avoir le kit de reprise. Rien n'est préparé
  ailleurs à l'avance.
- **Perte du compte Google des backups** : il ne resterait que les dumps locaux du VPS, soit
  7 jours. Pas de seconde destination hors VPS en V1.
- **CA OpenVPN** : non sauvegardée, par choix (voir §6.1).
- **Base managée avec réplica** (V2, SCRUM-96/97) : elle remplacera l'essentiel du §6.1 pour
  les données.

## 9. Exercices et journal

**Au moins un exercice à blanc par semestre.** Il se fait sur un **VPS jetable**, jamais sur la
production : on y déroule le §6.1 de bout en bout, avec un vrai dump de Drive. L'exercice
mesure le RTO réel et vérifie que le kit de reprise (§4) est complet, sans aucun accès à
l'ancien serveur. La reconstruction chronométrée de SCRUM-82 compte comme premier exercice.

Le test de restauration mensuel des dumps est un sujet à part (SCRUM-80).

| Date | Type | Scénario | RTO mesuré | RPO constaté | Écarts / tickets ouverts | Par |
|---|---|---|---|---|---|---|
| _à planifier dès qu'un VPS est disponible_ | exercice à blanc | §6.1 | — | — | — | — |

## 10. Historique du document

| Date | Changement | Par |
|---|---|---|
| 2026-12-18 | Première version (SCRUM-81), non testée faute de VPS | `LBT` |
| 2026-12-18 | Renvoi vers le blue-green (SCRUM-101) pour l'arrêt des écritures (§6.2) | `LBT` |

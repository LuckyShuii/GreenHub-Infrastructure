# Déploiement blue-green

> ⚠️ **À tester quand on aura un VPS.** Tout ce qui est décrit ici a été écrit et vérifié hors
> serveur :
> - lint, `--syntax-check` et rendu des fichiers compose (`docker compose config`) ;
> - script de bascule exécuté contre des faux `caddy`, `systemctl`, `curl` et `docker` ;
> - `rescue` du déploiement simulé.
>
> Rien n'a encore tourné sur une vraie machine. La liste de ce qu'il faut vérifier en premier
> est au §8.

Epic `SCRUM-101` : `SCRUM-102` (deux couleurs), `SCRUM-103` (bascule Caddy), `SCRUM-104`
(rollback).

## 1. Le principe

Deux exemplaires de la partie applicative tournent côte à côte, **blue** et **green**.
Chacun a son gateway, son backend et son IA. Caddy envoie tout le trafic vers **un seul** des
deux. Un déploiement se passe ainsi :

1. Il va dans la couleur **inactive**, sans toucher à celle qui sert.
2. Il démarre la nouvelle version et attend qu'elle soit saine.
3. Il la teste en direct.
4. Il bascule le trafic sur elle en **un seul `caddy reload`**, à chaud, sans couper de
   connexion.
5. Il laisse l'ancienne couleur allumée 10 minutes en filet de sécurité, puis l'éteint.

Si le test échoue, Caddy ne bouge pas, la couleur ratée est éteinte, et c'est tout.

```
                   ┌── 127.0.0.1:8081 ── greener-blue  (gateway, backend, ai) ──┐
WAN → Caddy ──────►┤                                                             ├──► postgres  (projet greener, partagé)
   (snippet = UNE  └── 127.0.0.1:8082 ── greener-green (gateway, backend, ai) ──┘     qdrant
    des deux)
```

| Projet compose | Fichier | Contenu |
|---|---|---|
| `greener` | `/opt/greener/docker-compose.yml` | postgres, qdrant : **une seule fois**, partagés |
| `greener-blue` | `/opt/greener/blue/docker-compose.yml` | gateway `:8081`, backend, ai |
| `greener-green` | `/opt/greener/green/docker-compose.yml` | gateway `:8082`, backend, ai |

**La couleur live est écrite à un seul endroit :** `/etc/caddy/greener-upstream.caddy`, le
snippet que le Caddyfile importe. Seul `greener-switch-color` l'écrit, et tout le reste le
lit : Ansible, `deploy.yml`, `make bg-status`.

## 2. L'activer

Le blue-green est désactivé par défaut. Il s'active par environnement, dans
`inventories/<env>/group_vars/all/vars.yml` :

```yaml
bluegreen_enabled: true
```

Les constantes partagées sont dans `group_vars/all/vars.yml` (`bluegreen_*`). On ne les
change pas sans raison : ports, chemin du snippet, couleur initiale, délai de grâce.

**Sur un VPS neuf**, on l'active dès le premier `make deploy`. Caddy démarre sur blue, et
blue est monté par le rôle `app_stack`.

**Sur un VPS qui tourne déjà en mono-stack** (gateway sur `:8080`), le premier replay après
activation provoque **une coupure courte, une seule fois** : Caddy pointe sur blue
(`:8081`) avant que blue ne soit monté. Ce replay fait les étapes suivantes :

1. Il rend le nouveau Caddyfile et recharge Caddy vers `:8081`.
2. Il monte le projet partagé, puis blue.
3. Il retire l'ancien gateway, l'ancien backend et l'ancienne IA, devenus orphelins du projet
   `greener`.

Pendant ce temps, Caddy répond `GREENER OK` au lieu de l'API. Postgres et ses données ne sont
**pas** touchés : même conteneur, même volume, même réseau. Ce replay est à faire à un moment
creux, en prévenant Discord.

## 3. Le déploiement automatique (CD)

Rien ne change côté CI. Le webhook lance `deploy.yml` comme avant. En mode blue-green,
`deploy.yml` fait ceci :

1. Il lit la couleur live dans le snippet. La cible est l'autre couleur.
2. Il lance `greener-switch-color hold <cible>`. Si la cible était encore dans son délai de
   grâce, son minuteur d'arrêt est annulé : il ne l'éteindra pas pendant le déploiement.
3. Il rend `/opt/greener/.env` et le compose de la cible, puis monte **toute** la cible
   (gateway, backend et IA) et attend qu'elle soit saine, au plus 25 min.
   - Les tags de départ sont ceux de la couleur **live**. Déployer un backend embarque donc
     l'IA qui sert actuellement, et pas celle d'il y a deux déploiements.
4. Il fait le smoke test à travers le gateway de la cible : `GET /health/db`, qui prouve que
   gateway, backend et base répondent, puis `GET /`. Les deux doivent répondre 200, avec 10
   essais espacés de 6 s.
5. Il bascule avec `sudo greener-switch-color <cible>`. Le script refait son propre health
   check, réécrit le snippet, lance `caddy validate` puis `systemctl reload caddy`.
6. Il met à jour `/opt/greener/deployed-versions.yml` avec les tags et la couleur qui servent
   désormais.
7. L'ancienne couleur s'éteint seule 10 min plus tard, via un timer systemd transitoire
   `greener-bg-teardown-<couleur>`.

**Si une étape échoue avant la bascule (étape 5) :** la cible est arrêtée
(`docker compose -p greener-<cible> down`), le déploiement sort en erreur et la CI le voit.
**Caddy n'a jamais été touché.** Il n'y a ni coupure, ni restauration, ni rien à faire
(SCRUM-104).

## 4. Rollback

**Rollback dans les 10 minutes après une bascule :** l'ancienne couleur tourne encore. Le
retour est un seul reload, quasi instantané.

```bash
make rollback ENV=production
```

**Rollback plus tard :** l'ancienne couleur a été éteinte. `make rollback` la rallume d'abord
(`--start`), puis bascule. Les images sont encore sur le disque, mais l'IA refait son
indexation au démarrage, donc ça prend plusieurs minutes. Pendant ce temps, le trafic reste
sur la couleur actuelle.

Les autres commandes :

```bash
make bg-status ENV=production                 # couleur live, santé des deux, arrêts programmés
make switch-color COLOR=blue ENV=production   # vers une couleur précise
```

Les mêmes opérations directement sur le VPS, via VPN et SSH :

```bash
greener-switch-color status
sudo greener-switch-color rollback            # ou: blue | green
sudo greener-switch-color rollback --start    # si l'autre couleur est éteinte
sudo greener-switch-color green --no-teardown # garder l'ancienne couleur allumée
sudo greener-switch-color green --force       # sans health check (dernier recours)
```

Le script refuse de basculer vers une couleur qui ne répond pas sur `/health/db`, sauf avec
`--force`. S'il échoue en cours de route, il remet l'ancien snippet en place et recharge
Caddy. Il écrit dans le journal : `journalctl -t greener-switch-color`.

**Limite à connaître :** après un déploiement **raté**, la couleur inactive contient la
version ratée (son compose a été réécrit). Il n'y a alors plus de « version d'avant » à
laquelle revenir en un reload, jusqu'au prochain déploiement réussi. La couleur live, elle,
n'a pas bougé.

## 5. Monitoring

Rien à changer dans les alertes ni dans les dashboards. Alloy (logs et cAdvisor) et le
collecteur de santé ramènent `greener-blue` et `greener-green` à `project="greener"`, et
ajoutent un label `color` :
- `{project="greener", color="green"}` pour ne voir qu'une couleur ;
- `container_name` distingue toujours chaque conteneur.

Pendant le chevauchement (déploiement plus délai de grâce), on voit **deux** backends et
**deux** IA. C'est normal.

L'exporter Postgres reste branché sur `greener_greener_internal`. Le réseau a gardé son nom
pour ça.

## 6. Points d'attention

- **RAM :** pendant un déploiement et les 10 min qui suivent, l'IA (le service le plus lourd)
  tourne **en double**. Il faut vérifier sur les specs du VPS acquis que
  `2 × app_stack_mem_limits.ai`, plus le backend en double, plus postgres, qdrant et le
  monitoring tiennent. Sinon, on réduit `bluegreen_grace` ou les limites mémoire.
- **Qdrant partagé :** les deux IA indexent la même base vectorielle au démarrage. Une
  indexation de la nouvelle IA pendant que l'ancienne sert est à valider avec `HJM` : les
  collections sont-elles recréées ou complétées ? Le service IA lui-même n'a pas été modifié
  (SCRUM-67).
- **Migrations rétro-compatibles :** les deux couleurs partagent la base. Une migration
  passée par la nouvelle version doit laisser l'ancienne fonctionner (ajouter une colonne,
  oui ; la renommer ou la supprimer, en deux déploiements). C'est à porter côté backend et QA
  (`MLR`, `JGD`, `ECY`), et ça vaut aussi pour un rollback.
- **Durée de déploiement :** un déploiement monte désormais la couleur entière, IA comprise,
  à froid si elle était éteinte. Il est donc plus long qu'avant. Un second pipeline qui
  attend le verrou du webhook abandonne après 15 min (`webhook_lock_timeout`) et doit être
  relancé.
- **Déclencheur CI :** le déploiement est piloté par le webhook existant. Toute évolution
  côté GitHub Actions (attendre le résultat, notifier, promouvoir) est du ressort de `ECY`.

## 7. Ce qui est où

| Quoi | Où |
|---|---|
| Rendu des couleurs, projet partagé | `roles/app_stack` (`tasks/bluegreen*.yml`, `templates/docker-compose.color.yml.j2`, `_app_services.yml.j2`) |
| Snippet, script de bascule, sudoers `deploy` | `roles/caddy` (`tasks/bluegreen.yml`, `templates/greener-switch-color.sh.j2`) |
| Déploiement couleur inactive, smoke test, bascule, `rescue` | `deploy.yml` |
| Rollback et bascule depuis un poste | `rollback.yml`, `make rollback` / `switch-color` / `bg-status` |
| Repli des projets dans le monitoring | `roles/monitoring` (`config.alloy.j2`, `greener-container-health.sh`) |

Pourquoi `app_stack` et pas le rôle `docker`, comme le disait la DoD de SCRUM-102 : le rôle
`docker` installe le moteur et rien d'autre. Ce qui tourne dessus a toujours été rendu par
`app_stack`. Y mettre les couleurs aurait fait deux rendus du même compose.

## 8. À tester quand on aura un VPS

Dans cet ordre, sur staging d'abord :

1. `bluegreen_enabled: true`, puis `make deploy`. Vérifier :
   - `make bg-status` répond, blue est live ;
   - `curl https://api.<domaine>/health/db` répond 200.
2. Déclencher un déploiement backend par le webhook. Vérifier :
   - green monte, le smoke test passe, la bascule a lieu ;
   - l'annotation Grafana affiche la couleur ;
   - blue s'éteint après 10 min (`systemctl list-timers 'greener-bg-*'`).
3. Faire `make rollback` dans les 10 min, puis après, avec `--start`. Mesurer le temps de
   retour dans chaque cas.
4. Faire échouer exprès un déploiement (image dont `/health/db` répond 500). Vérifier que
   Caddy reste sur la couleur live et que la cible est arrêtée.
5. Pendant un déploiement :
   - mesurer la RAM au pic (deux IA) ;
   - vérifier avec `HJM` le comportement de qdrant ;
   - ajuster `app_stack_bg_wait_timeout` à la durée réelle d'un démarrage à froid de l'IA.
6. Vérifier que les dashboards et alertes affichent toujours les conteneurs, et que le label
   `color` est présent.
7. Faire la migration mono-stack → blue-green sur un staging qui tourne (§2), et mesurer la
   coupure.

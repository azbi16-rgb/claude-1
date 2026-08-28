# Relier ce PC à un autre PC avec Tailscale

Guide pour connecter le Dell G5 5590 (Windows) à une autre machine — PC de
bureau, portable, Mac, Linux, téléphone — par un **réseau privé chiffré**, sans
ouvrir le moindre port sur la box.

Deux façons de procéder :

- **Automatique** — lancer [`scripts/connect-tailscale.ps1`](scripts/connect-tailscale.ps1)
- **Manuelle / pilotée par Claude Code** — suivre les étapes ci-dessous

---

## 1. Ce que Tailscale fait, et ce qu'il ne fait pas

Tailscale monte un tunnel **WireGuard** entre vos machines. Chacune reçoit une
adresse fixe en `100.x.y.z` qui ne change plus, où que soit la machine :
à la maison, en 4G, derrière le Wi-Fi d'un hôtel.

Ce qu'il apporte :

- pas de redirection de port sur la box, pas d'IP publique fixe à louer ;
- fonctionne même derrière un **CGNAT** (fibre d'opérateur, partage de
  connexion mobile), là où une redirection de port est impossible ;
- trafic chiffré de bout en bout, même quand il passe par un relais ;
- gratuit jusqu'à 100 appareils et 3 utilisateurs (offre Personal).

Ce qu'il n'apporte pas :

- ce **n'est pas un VPN d'anonymat** : il relie vos machines entre elles, il ne
  masque pas votre navigation ;
- il ne partage aucun fichier ni écran par lui-même. Il transporte, c'est tout :
  le partage Windows, le Bureau à distance ou Ollama font le reste ;
- il ne réveille pas une machine éteinte. Les deux PC doivent être allumés.

---

## 2. Avant de commencer

| Prérequis | Détail |
| --- | --- |
| Un compte Tailscale | Création gratuite, connexion via Google, Microsoft ou GitHub |
| **Le même compte sur les deux PC** | C'est le piège numéro un : deux comptes = deux réseaux qui ne se voient pas |
| Les deux machines allumées | Une machine en veille apparaît « hors ligne » |
| PowerShell en administrateur | Pour l'installation et pour `tailscale up` |

---

## 3. Le chemin automatique

Sur le PC Windows, dans PowerShell **en administrateur** :

```powershell
git clone https://github.com/azbi16-rgb/claude-1.git
cd claude-1

# 1. Simulation : montre ce qui serait fait, n'installe et ne connecte rien
.\scripts\connect-tailscale.ps1 -DryRun

# 2. Installation et connexion (un navigateur s'ouvre pour l'authentification)
.\scripts\connect-tailscale.ps1

# 3. Vérifier la liaison avec l'autre PC, une fois celui-ci connecté
.\scripts\connect-tailscale.ps1 -Machine pc-bureau
```

Si PowerShell refuse d'exécuter le script :

```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
```

### Options

| Option | Rôle |
| --- | --- |
| `-DryRun` | Simulation : seules les commandes de lecture sont exécutées |
| `-Machine <nom>` | Nom, nom complet ou adresse `100.x` de l'autre PC, dont la liaison sera testée |
| `-AuthKey <clé>` | Connexion sans navigateur, avec une clé `tskey-auth-...` générée dans la console d'administration |
| `-ShareOllama` | Publie l'IA locale sur le réseau privé (voir [§ 6](#6-utiliser-lia-locale-depuis-lautre-pc)) |

Le nom de la machine est tolérant : `pc-bureau`, `PC-Bureau`, `bureau`,
`pc-bureau.votre-tailnet.ts.net` ou `100.64.10.20` désignent la même machine.
En revanche, si un fragment correspond à **plusieurs** machines, le script
s'arrête et les liste au lieu d'en choisir une au hasard.

### Ce que fait le script

1. Cherche `tailscale.exe`, y compris hors du `PATH`
2. L'installe par `winget` s'il est absent
3. Affiche la version et l'état du service
4. Connecte la machine au réseau (`tailscale up`), puis **revérifie l'état**
5. Affiche le nom et l'adresse `100.x` de ce PC
6. Liste les machines visibles et **prouve la liaison avec `tailscale ping`**
7. Publie éventuellement Ollama sur la seule interface Tailscale

### Ce qu'il ne fait pas

Il ne supprime rien, ne désinstalle rien, et la seule configuration système
qu'il peut modifier est la variable utilisateur `OLLAMA_HOST` — uniquement avec
`-ShareOllama`. Un test du dépôt vérifie ces deux points à chaque exécution de
`npm test`.

---

## 4. Le chemin manuel

### 4.1 Sur ce PC (Windows)

```powershell
winget install --id tailscale.tailscale --accept-package-agreements --accept-source-agreements
```

Ouvrir ensuite un **nouveau** terminal — le `PATH` doit être rechargé — puis :

```powershell
tailscale up
```

Un navigateur s'ouvre : connectez-vous. Si la commande reste introuvable,
l'exécutable est dans `C:\Program Files\Tailscale\tailscale.exe`.

Relever l'adresse attribuée :

```powershell
tailscale ip -4
```

### 4.2 Sur l'autre machine

| Système | Installation |
| --- | --- |
| Windows | `winget install --id tailscale.tailscale` puis `tailscale up` |
| macOS | App Store, ou `brew install --cask tailscale` |
| Linux | `curl -fsSL https://tailscale.com/install.sh \| sh` puis `sudo tailscale up` |
| Android / iOS | Play Store ou App Store |

**Connectez-vous avec le même compte que sur le premier PC.** C'est ce qui les
place dans le même réseau (le « tailnet »).

### 4.3 Vérifier que les deux se voient

```powershell
tailscale status
```

Chaque machine du réseau apparaît avec son adresse `100.x`, son système et son
état. Si l'autre PC n'apparaît pas, c'est presque toujours qu'il est connecté
avec un autre compte.

---

## 5. L'étape que tout le monde oublie

```powershell
tailscale ping pc-bureau
```

`tailscale ping` teste le tunnel lui-même, et non l'ICMP du système. C'est une
distinction qui compte : le pare-feu Windows bloque le `ping` classique par
défaut, si bien qu'un `ping 100.64.10.20` peut échouer alors que la liaison
fonctionne parfaitement.

Trois réponses possibles :

| Réponse | Sens | À faire |
| --- | --- | --- |
| `pong ... via 82.65.1.2:41641` | Liaison **directe** entre les deux machines | Rien, c'est le meilleur cas |
| `pong ... via DERP(fra)` | Liaison **relayée** par un serveur Tailscale | Fonctionne, mais latence plus élevée — voir ci-dessous |
| `no reply` | Aucune liaison | L'autre machine est éteinte, en veille, ou sur un autre compte |

Une liaison relayée reste chiffrée de bout en bout : le relais ne voit passer
que des octets illisibles. Elle signale simplement que les deux routeurs
n'arrivent pas à établir un chemin direct. Pour comprendre pourquoi :

```powershell
tailscale netcheck
```

Un `Port mapping: no` et un NAT dit « hard » côté box expliquent en général le
recours au relais. Activer l'UPnP ou le PCP sur la box suffit souvent à
retomber sur une liaison directe.

---

## 6. Utiliser l'IA locale depuis l'autre PC

C'est le cas d'usage de ce dépôt : le Dell G5 possède le GPU et fait tourner
le modèle ; l'autre machine s'en sert à distance, sans rien installer de lourd.

Par défaut, Ollama n'écoute que sur `127.0.0.1` : il est injoignable depuis
l'extérieur, même par Tailscale. Trois étapes pour l'ouvrir — et uniquement sur
le réseau privé.

### 6.1 Publier Ollama sur l'adresse Tailscale

```powershell
.\scripts\connect-tailscale.ps1 -Machine pc-bureau -ShareOllama
```

Ou à la main, en remplaçant l'adresse par celle de ce PC :

```powershell
[Environment]::SetEnvironmentVariable('OLLAMA_HOST','100.101.102.103:11434','User')
```

Le script se lie à l'adresse Tailscale **et à elle seule**, jamais à `0.0.0.0` :
le modèle reste invisible depuis le réseau local et depuis un Wi-Fi public.

Quittez ensuite Ollama par la zone de notification et relancez-le : la variable
n'est lue qu'au démarrage.

### 6.2 Autoriser le port dans le pare-feu

Dans un PowerShell **administrateur**, sur le PC qui héberge le modèle :

```powershell
New-NetFirewallRule -DisplayName "Ollama via Tailscale" -Direction Inbound `
  -Protocol TCP -LocalPort 11434 -RemoteAddress 100.64.0.0/10 -Action Allow
```

`100.64.0.0/10` est la plage d'adresses utilisée par Tailscale : la règle
n'autorise donc que les machines de votre réseau privé, et rien d'autre.

### 6.3 Tester depuis l'autre PC

```powershell
curl http://100.101.102.103:11434/api/tags
```

La liste des modèles installés doit s'afficher. À partir de là :

```powershell
# Client Ollama sur l'autre PC, pointé vers le GPU du Dell G5
$env:OLLAMA_HOST = "100.101.102.103:11434"
ollama run qwen3:8b
```

Pour l'extension **Continue** dans VS Code, sur l'autre PC
(`~/.continue/config.yaml`) :

```yaml
models:
  - name: Qwen3 8B distant
    provider: ollama
    model: qwen3:8b
    apiBase: http://100.101.102.103:11434
    roles:
      - chat
      - edit
```

Pour **Open WebUI**, indiquer la même adresse comme URL d'API Ollama.

### 6.4 Le point de sécurité

**Ollama n'a aucun mot de passe.** Toute machine de votre tailnet peut donc
utiliser le modèle, lire la liste des modèles et en télécharger d'autres. Tant
que le tailnet ne contient que vos appareils, c'est sans conséquence. Deux
règles à ne pas enfreindre :

- ne jamais rediriger le port 11434 sur la box, ni lier Ollama à `0.0.0.0` ;
- si vous partagez une machine avec un tiers (fonction « Share » de la console),
  restreindre ses droits par une ACL avant, pas après.

---

## 7. Autres usages courants

### Bureau à distance

```powershell
mstsc /v:100.64.10.20
```

Le Bureau à distance doit être activé sur la machine cible, qui doit tourner
sous Windows **Pro** ou Entreprise — l'édition Famille ne sait que se connecter,
pas recevoir.

### Transfert de fichiers (Taildrop)

```powershell
tailscale file cp .\rapport.pdf pc-bureau:
tailscale file get .
```

### Partage Windows classique

L'adresse Tailscale s'utilise comme n'importe quelle adresse locale :

```text
\\100.64.10.20\partage
```

### SSH

Depuis Windows, `ssh utilisateur@100.64.10.20` fonctionne dès qu'un serveur SSH
tourne en face. `tailscale ssh`, qui gère l'authentification à votre place, est
disponible côté serveur sous Linux et macOS, mais pas sous Windows.

---

## 8. Sécurité et durée de vie

**Les clés d'authentification sont des secrets.** Une clé `tskey-auth-...`
inscrit n'importe quelle machine dans votre réseau. Le script ne l'affiche
jamais et ne l'écrit dans aucun fichier ; ne la collez pas dans un dépôt Git,
et préférez une clé à usage unique ou éphémère.

**Les clés de machine expirent au bout de 180 jours.** C'est la mauvaise
surprise classique : un PC parfaitement configuré disparaît du réseau six mois
plus tard. Pour une machine fixe, désactivez l'expiration dans la console
d'administration (menu de la machine → *Disable key expiry*).

**N'activez pas un nœud de sortie sans raison.** Un « exit node » fait passer
*tout* le trafic internet d'une machine par l'autre : utile en déplacement,
inutile et coûteux en latence entre deux PC de la même maison.

**Le réseau est privé, pas cloisonné.** Par défaut, toutes vos machines se
voient. Pour restreindre qui joint quoi, la console d'administration propose des
ACL, à réserver au cas où vous partagez une machine avec quelqu'un d'autre.

---

## 9. Dépannage

| Symptôme | Cause probable | Correction |
| --- | --- | --- |
| `tailscale` : commande introuvable | `PATH` pas rechargé | Ouvrir un nouveau terminal, ou utiliser `C:\Program Files\Tailscale\tailscale.exe` |
| `Access denied` sur `tailscale up` | PowerShell sans droits | Relancer en administrateur, ou se connecter depuis l'icône Tailscale |
| L'autre PC n'apparaît pas dans `tailscale status` | Compte différent | Vérifier que les deux machines utilisent le même compte |
| La machine est listée « hors ligne » | Veille ou extinction | La réveiller ; désactiver la mise en veille pour un PC serveur |
| `ping 100.x` échoue mais `tailscale ping` répond | Pare-feu Windows bloquant l'ICMP | Normal, aucun correctif nécessaire |
| `pong ... via DERP` | NAT strict des deux côtés | `tailscale netcheck`, puis activer l'UPnP sur la box |
| `curl` vers le port 11434 sans réponse | Ollama non relancé, ou pare-feu | Relancer Ollama, puis appliquer la règle du [§ 6.2](#62-autoriser-le-port-dans-le-pare-feu) |
| Une machine disparaît après quelques mois | Expiration de la clé | Se reconnecter, puis désactiver l'expiration |
| Coupure au changement de réseau | Renégociation du tunnel | Se rétablit seul en quelques secondes |

---

## 10. Revenir en arrière

```powershell
# Couper le réseau privé sans rien désinstaller
tailscale down

# Retirer complètement cette machine du réseau
tailscale logout

# Rendre Ollama de nouveau strictement local
[Environment]::SetEnvironmentVariable('OLLAMA_HOST',$null,'User')

# Retirer la règle de pare-feu (PowerShell administrateur)
Remove-NetFirewallRule -DisplayName "Ollama via Tailscale"

# Désinstaller Tailscale
winget uninstall --id tailscale.tailscale
```

Pensez également à supprimer la machine dans la console d'administration
Tailscale : la désinstallation locale ne l'y efface pas.

---

## 11. Prompt prêt à coller dans Claude Code

Si vous préférez laisser Claude Code piloter la connexion :

```text
Connecte ce PC Windows à un autre PC via Tailscale. Les deux machines
utiliseront le même compte Tailscale. Montre-moi la sortie de chaque commande.

1. Vérifie si Tailscale est déjà présent :
   powershell -c "tailscale version"
   S'il est absent, installe-le :
   powershell -c "winget install --id tailscale.tailscale --accept-package-agreements --accept-source-agreements"

2. Connecte la machine au réseau : powershell -c "tailscale up"
   Dis-moi clairement qu'un navigateur va s'ouvrir et que je dois utiliser LE
   MÊME compte que sur l'autre PC.

3. Donne-moi le nom et l'adresse 100.x de ce PC :
   powershell -c "tailscale ip -4"

4. Liste les machines visibles : powershell -c "tailscale status"
   Si l'autre PC n'y figure pas, ARRÊTE-TOI et dis-le : il n'est pas connecté
   au même compte.

5. IMPORTANT : prouve la liaison avec powershell -c "tailscale ping <machine>"
   et dis-moi si elle est directe ou relayée par un serveur DERP.

6. Seulement si je te le demande, publie Ollama sur le réseau privé :
   powershell -c "[Environment]::SetEnvironmentVariable('OLLAMA_HOST','<adresse-100.x>:11434','User')"
   puis rappelle-moi de quitter et relancer Ollama, et donne-moi la commande de
   pare-feu à exécuter en administrateur.

Règles : ne supprime aucun fichier, ne touche à aucune autre configuration
système, ne lie jamais Ollama à 0.0.0.0. Si une étape échoue, montre-moi
l'erreur complète et ARRÊTE-TOI au lieu de contourner.
```

# Connexion à l'API Deriv

Client PowerShell minimal, en **lecture seule**, pour ouvrir une session sur
l'API Deriv depuis le PC Windows : vérification du jeton, état du compte,
symboles ouverts, dernières cotations.

## Sécurité du jeton, à lire d'abord

Un jeton API Deriv vaut un mot de passe : il donne accès au compte sans
authentification supplémentaire.

- **Un jeton envoyé dans une conversation, un ticket ou un message est
  compromis.** Révoquez-le et régénérez-en un : *app.deriv.com* → **Paramètres**
  → **Jetons API** → supprimer la ligne concernée.
- **Ne créez que la portée nécessaire.** Pour consulter, `read` suffit. Les
  portées `trade`, `payments` et `admin` permettent de passer des ordres et de
  déplacer des fonds : le script vous avertit s'il en détecte une.
- **Ne mettez jamais le jeton dans un fichier du dépôt.** Le script le lit dans
  une variable d'environnement, et un test échoue si un jeton se glisse dans
  les sources.
- **Commencez sur le compte de démonstration** (identifiant commençant par
  `VRTC`). Le script signale explicitement un compte réel.

## Créer le jeton

1. Ouvrir *app.deriv.com*, se connecter.
2. **Paramètres** → **Jetons API**.
3. Nommer le jeton, cocher **Read** uniquement, valider.
4. Copier la valeur affichée : elle n'est plus visible ensuite.

## Utilisation

Dans PowerShell, sur le PC Windows :

```powershell
# Le jeton reste dans la session en cours, pas dans un fichier
$env:DERIV_API_TOKEN = 'votre-jeton'

.\scripts\deriv\Connect-DerivApi.ps1
```

Sortie attendue :

```text
Connexion a wss://ws.derivws.com/websockets/v3?app_id=1089&l=FR
  [OK] canal WebSocket ouvert

Compte
  identifiant : VRTC1234567
  type        : demo
  devise      : USD
  solde       : 10000
  pays        : fr
  portee      : read
  comptes     : VRTC1234567(USD) demo

Marche
  symboles disponibles  : 3
  ouverts maintenant    : 2
  dont synthetiques     : 2

Dernieres cotations : R_75 (Volatility 75 Index)
  2026-08-10 12:32:15  1006
  ...

Connexion operationnelle. Derniere cotation vieille de 1 s.
```

Le script n'affiche jamais le jeton et ne l'écrit nulle part.

### Options

| Paramètre | Rôle | Défaut |
| --- | --- | --- |
| `-Token` | Jeton API | `$env:DERIV_API_TOKEN` |
| `-AppId` | Identifiant d'application Deriv | `1089` (app publique de démonstration) |
| `-Symbol` | Symbole interrogé pour les cotations | `R_75` (Volatility 75, ouvert 24/7) |
| `-TimeoutSec` | Délai maximal par opération réseau | `20` |
| `-NoTick` | Vérifie seulement la validité du jeton | — |
| `-Endpoint` | Point de terminaison WebSocket, pour les tests | `wss://ws.derivws.com/websockets/v3` |

Exemples :

```powershell
# Vérifier uniquement que le jeton est valide
.\scripts\deriv\Connect-DerivApi.ps1 -NoTick

# Cotations d'un autre synthétique
.\scripts\deriv\Connect-DerivApi.ps1 -Symbol R_100
```

Pour conserver le jeton entre deux sessions PowerShell, sans le stocker dans le
dépôt :

```powershell
[Environment]::SetEnvironmentVariable('DERIV_API_TOKEN', 'votre-jeton', 'User')
```

## Ce que le script fait, et ne fait pas

Il envoie trois requêtes, toutes en consultation :

| Requête | Rôle |
| --- | --- |
| `authorize` | Valide le jeton, retourne compte, devise, solde, portées |
| `active_symbols` | Liste les marchés et repère ceux qui sont ouverts |
| `ticks_history` | Récupère les dernières cotations du symbole demandé |

Il **ne passe aucun ordre** et n'accède pas au guichet. Un test du dépôt échoue
si les mots-clés d'exécution apparaissent dans le fichier : la garantie est
vérifiée, pas seulement promise.

## Tests

```bash
npm test
```

La suite lance un **faux serveur Deriv** sur la boucle locale
(`scripts/tests/Start-MockDerivApi.ps1`) et fait tourner le client contre lui :
session complète, jeton refusé, symbole inconnu, jeton absent. Aucun réseau,
aucun compte réel, aucun jeton nécessaire.

## Se connecter depuis le cloud (session Claude Code web)

Par défaut, une session cloud tourne avec l'accès réseau **Trusted** : seuls les
dépôts de paquets, GitHub et quelques SDK sont joignables. Deriv n'y est pas, et
le proxy répond `403` au `CONNECT` — sur `ws.derivws.com` comme sur
`api.deriv.com`.

Ce n'est pas une impasse : le niveau d'accès réseau est un réglage de
l'environnement, que vous contrôlez.

| Niveau | Sorties autorisées |
| --- | --- |
| **None** | Aucune |
| **Trusted** (défaut) | Liste par défaut : paquets, GitHub, SDK cloud |
| **Custom** | Votre propre liste, avec ou sans la liste par défaut |
| **Full** | Tout domaine |

### Autoriser Deriv

1. Ouvrir [claude.ai/code](https://claude.ai/code).
2. Cliquer l'icône de nuage portant le nom de l'environnement, juste au-dessus
   de la zone de message. Il n'existe pas de page de réglages séparée.
3. Survoler l'environnement utilisé, cliquer l'icône d'engrenage.
4. Passer **Network access** de *Trusted* à **Custom**.
5. Dans **Allowed domains**, un domaine par ligne :

   ```text
   ws.derivws.com
   *.derivws.com
   api.deriv.com
   ```

6. Cocher **Also include default list of common package managers**, sinon npm,
   GitHub et l'installation de PowerShell cessent de fonctionner.
7. Enregistrer, puis **démarrer une nouvelle session** : une session en cours ne
   relit pas la configuration.

Le client fonctionne tel quel derrière ce proxy : .NET route automatiquement le
WebSocket par `HTTPS_PROXY`, ce qui a été vérifié dans le conteneur. Seule
l'autorisation manque. Une fois le domaine ajouté :

```bash
pwsh -File scripts/deriv/Connect-DerivApi.ps1 -Token "$DERIV_API_TOKEN"
```

### Le jeton dans un environnement cloud

Le champ **Environment variables** de l'environnement n'est **pas** un coffre à
secrets : toute personne qui utilise cet environnement peut lire les valeurs, et
chaque session en reçoit une copie. Pour un environnement personnel, le risque
vous appartient. Pour un environnement partagé, ne l'y mettez pas : passez le
jeton dans le message qui lance la session, ou renoncez au cloud pour cet usage.

Dans tous les cas, réservez au cloud un jeton **`read` sur compte démo**,
distinct de celui du PC, révocable sans conséquence.

### Ce qui n'est pas un pont

Faire transiter la connexion par un relais WebSocket public ou un service tiers
contournerait la politique réseau au lieu de la régler. C'est un
contournement, pas un pont : le trafic échapperait au filtrage prévu, et le
jeton traverserait un intermédiaire inconnu. La liste blanche est la voie
prévue, et elle prend une minute.

À noter : le trafic des **connecteurs MCP** ne passe pas par cette liste
blanche. Un serveur MCP exposant Deriv ou MetaTrader 5 joindrait donc le compte
sans toucher au niveau d'accès réseau — c'est l'autre pont possible, à condition
de disposer d'un tel serveur.

## Dépannage

| Symptôme | Cause probable et remède |
| --- | --- |
| `connexion impossible` derrière un proxy | La destination est refusée par la politique réseau. Le message nomme le proxy et l'hôte à autoriser : voir [Se connecter depuis le cloud](#se-connecter-depuis-le-cloud-session-claude-code-web). |
| `API Deriv [InvalidToken]` | Jeton révoqué, mal copié, ou espace en trop. Régénérez-le. |
| `API Deriv [RateLimit]` | Trop d'appels : attendre une minute. |
| Erreur TLS / `SecurityProtocol` | PowerShell 5.1 ancien ; le script force TLS 1.2, sinon utiliser PowerShell 7. |
| `symbole ... inconnu de l'API` | Le symbole n'existe pas sous cet `app_id`. Le message liste des exemples valides. |
| Le script ne démarre pas | `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` |

## Références

- Documentation de l'API : <https://developers.deriv.com/>
- Explorateur de requêtes : <https://api.deriv.com/api-explorer>

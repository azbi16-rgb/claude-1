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

## Dépannage

| Symptôme | Cause probable et remède |
| --- | --- |
| `connexion impossible ... 403` | Un proxy ou un pare-feu bloque `ws.derivws.com`. C'est notamment le cas de l'environnement conteneurisé de Claude Code : le script doit être lancé depuis le PC. |
| `API Deriv [InvalidToken]` | Jeton révoqué, mal copié, ou espace en trop. Régénérez-le. |
| `API Deriv [RateLimit]` | Trop d'appels : attendre une minute. |
| Erreur TLS / `SecurityProtocol` | PowerShell 5.1 ancien ; le script force TLS 1.2, sinon utiliser PowerShell 7. |
| `symbole ... inconnu de l'API` | Le symbole n'existe pas sous cet `app_id`. Le message liste des exemples valides. |
| Le script ne démarre pas | `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` |

## Références

- Documentation de l'API : <https://developers.deriv.com/>
- Explorateur de requêtes : <https://api.deriv.com/api-explorer>

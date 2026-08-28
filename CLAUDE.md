# Consignes pour Claude Code

Dépôt de documentation et d'outillage pour installer une **IA locale** (Ollama +
Qwen3) sur un PC Windows — un Dell G5 5590 : i7-9750H, 16 Go de RAM, GPU NVIDIA
de 4 ou 6 Go de VRAM — puis relier ce PC à une autre machine par un réseau privé
**Tailscale**, notamment pour y partager l'IA locale.

La langue du dépôt est le **français**, y compris les messages de commit.

## Structure

| Chemin | Rôle |
| --- | --- |
| `README.md` | Point d'entrée, démarrage rapide |
| `INSTALL-IA-LOCALE.md` | Guide détaillé de l'IA locale |
| `TAILSCALE.md` | Guide détaillé du réseau privé entre deux PC |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/connect-tailscale.ps1` | Connexion Tailscale automatisée sous Windows |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/lib/Resolve-TailscalePeer.ps1` | Lecture du statut Tailscale et désignation d'une machine, isolées pour être testables |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe, encodage, règles métier, garde-fous |

## Commandes

```bash
npm run lint    # linter Markdown (markdownlint-cli2)
npm test        # tests PowerShell
```

Les tests tournent sous **PowerShell 7 pour Linux**, installé par le hook
`SessionStart`. Ils ne dépendent d'aucun module externe : ni Pester, ni
PSScriptAnalyzer, car PSGallery est bloqué par la politique réseau. Le parseur
intégré à PowerShell suffit à valider la syntaxe.

## Règles à respecter

**Ne jamais dupliquer une règle métier.** Chacune vit dans un seul fichier de
`scripts/lib/`, chargé par `dot-sourcing`, et les tests la vérifient cas par
cas :

- la règle VRAM → modèle dans `Select-LocalModel.ps1` ;
- la lecture du statut Tailscale et la désignation d'une machine dans
  `Resolve-TailscalePeer.ps1`.

Un test échoue explicitement si un script cesse d'appeler la fonction
correspondante, ou s'il la redéfinit chez lui.

**Les scripts ne doivent rien détruire.** Pas de `Remove-Item`, pas de
suppression de fichier, pas de désinstallation. Chaque script déclare la
configuration système qu'il a le droit de modifier, et **rien d'autre** :

| Script | Seule écriture persistante autorisée |
| --- | --- |
| `install-ia-locale.ps1` | `OLLAMA_CONTEXT_LENGTH` |
| `connect-tailscale.ps1` | `OLLAMA_HOST`, et uniquement avec `-ShareOllama` |

Ces deux points sont vérifiés par les tests, script par script. Les commandes
qui touchent au pare-feu ou désinstallent quelque chose restent documentées
dans le Markdown, à exécuter à la main.

**Toute étape doit être vérifiable.** Un script s'arrête à la première erreur
plutôt que de la contourner, et se termine par une preuve :

- `ollama ps` prouve que le modèle tourne bien sur le GPU. Un modèle qui déborde
  de la VRAM voit sa vitesse divisée par trois ou quatre **sans aucun message
  d'erreur** ;
- `tailscale ping` prouve que le tunnel chiffré fonctionne, et distingue une
  liaison directe d'une liaison relayée. Le `ping` ICMP classique, lui, échoue
  souvent alors que la liaison est bonne : le pare-feu Windows le bloque.

**Les seuils de VRAM se justifient par le calcul.** Ils ne sont pas arbitraires :
poids du modèle + cache KV + ~500 Mo réservés par le système. Modifier un seuil
implique de mettre à jour le commentaire qui l'explique et les cas de test
correspondants.

**Ollama ne se lie jamais à `0.0.0.0`.** Le partage sur le tailnet passe par
l'adresse Tailscale de la machine, et par elle seule : sinon le modèle, qui n'a
aucun mot de passe, deviendrait joignable depuis le réseau local et depuis un
Wi-Fi public. Un test vérifie ce point.

## Pièges connus

- **PSGallery et huggingface.co sont bloqués** par la politique réseau du
  conteneur. npm, PyPI et `packages.microsoft.com` passent. Inutile de tenter
  d'installer PSScriptAnalyzer ou de télécharger des poids de modèle ici.
- **Les scripts `.ps1` visent Windows** mais doivent rester analysables sous
  Linux : privilégier `Join-Path` aux séparateurs `\` en dur.
- **Pas d'accents dans les fichiers `.ps1`** : ils sont exécutés par
  `powershell.exe` 5.1 sous Windows, dont l'encodage par défaut n'est pas UTF-8.
  Un test refuse tout caractère non ASCII dans un `.ps1`. Les accents sont en
  revanche bienvenus dans les fichiers Markdown.
- **Les tests tournent sous Linux** : un script qui appelle une API réservée à
  Windows doit rester chargeable ailleurs. `connect-tailscale.ps1` renvoie
  `$null` plutôt que d'échouer quand il ne peut pas déterminer les droits
  administrateur.

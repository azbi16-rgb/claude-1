# Consignes pour Claude Code

Dépôt personnel réunissant deux outils indépendants :

1. **IA locale** — documentation et script d'installation d'Ollama + Qwen3 sur
   un PC Windows (Dell G5 5590 : i7-9750H, 16 Go de RAM, GPU NVIDIA de 4 ou
   6 Go de VRAM).
2. **Backtest SMC** — système Python de test d'une stratégie Smart Money
   Concepts sur XAUUSD en M5, ratio 1:1.

La langue du dépôt est le **français**, y compris les messages de commit.

## Structure

| Chemin | Rôle |
| --- | --- |
| `README.md` | Point d'entrée, démarrage rapide |
| `INSTALL-IA-LOCALE.md` | Guide détaillé de l'IA locale |
| `scripts/install-ia-locale.ps1` | Installation automatisée sous Windows |
| `scripts/lib/Select-LocalModel.ps1` | Règle VRAM → modèle, isolée pour être testable |
| `scripts/tests/run-tests.ps1` | Tests : syntaxe des scripts + logique de choix |
| `backtest-smc/` | Backtest SMC — voir son propre `README.md` |
| `backtest-smc/smc/` | Le paquet Python, une couche par fichier |
| `backtest-smc/tests/` | 125 tests pytest |
| `backtest-smc/outils/` | Générateur de données synthétiques |

## Commandes

```bash
npm run lint         # linter Markdown (markdownlint-cli2)
npm test             # tests PowerShell
npm run test:python  # tests du backtest SMC
npm run test:all     # les deux
```

Les tests tournent sous **PowerShell 7 pour Linux**, installé par le hook
`SessionStart`. Ils ne dépendent d'aucun module externe : ni Pester, ni
PSScriptAnalyzer, car PSGallery est bloqué par la politique réseau. Le parseur
intégré à PowerShell suffit à valider la syntaxe.

## Règles à respecter — backtest SMC

**Ne jamais laisser une décision consulter une barre future.** C'est la règle
qui fonde tout le reste. Chaque objet détecté porte l'indice de la barre à
partir de laquelle il est connaissable (`connu_a`), et un ordre né à la clôture
de la barre `i` n'est éligible qu'à `i + 1`. `tests/test_integrite.py` rejoue
chaque décision sur une série tronquée juste après la barre qui l'a produite et
exige un ordre identique : toute modification de `signals.py` ou `structure.py`
doit laisser ce test passer.

**Garder `signals` et `engine` séparés.** La décision ne connaît pas
l'exécution, l'exécution ne connaît pas le modèle. C'est cette frontière qui
rend l'absence de fuite vérifiable.

**Les données OHLC sont des BID**, `ask = bid + spread`, convention
MetaTrader. Un achat s'ouvre à l'ask et se ferme au bid. Modifier la mécanique
d'exécution implique de recalculer à la main les prix attendus dans
`tests/test_engine.py` — chaque test y vérifie un chiffre, pas une intention.

**Le R se mesure sur le risque planifié**, celui qui a servi à dimensionner la
position, jamais sur le risque réalisé après un remplissage amélioré par un
gap. Sinon les multiples se retrouvent gonflés dans les deux sens.

**Rester pessimiste par défaut.** Barre ambiguë → le stop l'emporte. Pas de
réouverture sur la barre qui vient de fermer une position. Le mode `optimiste`
sert à mesurer un écart, jamais à conclure.

**Ne pas conclure sur des données synthétiques.** Le générateur produit du
bruit : il valide le moteur, jamais la stratégie. Sur ce bruit, l'espérance
doit rester négative — un test échoue si elle devient positive.

## Règles à respecter — IA locale

**Ne jamais dupliquer la règle VRAM → modèle.** Elle vit dans
`scripts/lib/Select-LocalModel.ps1` et nulle part ailleurs. Le script
d'installation la charge par `dot-sourcing`, les tests la vérifient cas par cas.
Un test échoue explicitement si le script cesse d'appeler `Select-LocalModel`.

**Le script d'installation ne doit rien détruire.** Pas de `Remove-Item`, pas de
suppression de fichier, pas de modification de configuration système autre que
la variable `OLLAMA_CONTEXT_LENGTH`. Un test vérifie ce point.

**Toute étape doit être vérifiable.** Le script s'arrête à la première erreur
plutôt que de la contourner, et se termine par un `ollama ps` qui prouve que le
modèle tourne bien sur le GPU. C'est le cœur de l'outil : un modèle qui déborde
de la VRAM voit sa vitesse divisée par trois ou quatre **sans aucun message
d'erreur**.

**Les seuils de VRAM se justifient par le calcul.** Ils ne sont pas arbitraires :
poids du modèle + cache KV + ~500 Mo réservés par le système. Modifier un seuil
implique de mettre à jour le commentaire qui l'explique et les cas de test
correspondants.

## Pièges connus

- **PSGallery et huggingface.co sont bloqués** par la politique réseau du
  conteneur. npm, PyPI et `packages.microsoft.com` passent. Inutile de tenter
  d'installer PSScriptAnalyzer ou de télécharger des poids de modèle ici.
- **Les scripts `.ps1` visent Windows** mais doivent rester analysables sous
  Linux : privilégier `Join-Path` aux séparateurs `\` en dur.
- **Pas d'accents dans les fichiers `.ps1`** : ils sont exécutés par
  `powershell.exe` 5.1 sous Windows, dont l'encodage par défaut n'est pas UTF-8.
  Les accents sont en revanche bienvenus dans les fichiers Markdown et dans le
  code Python, qui est lu en UTF-8.
- **Le code Python suit la même règle que les `.ps1` : sans accents.** Le
  rapport de backtest est affiché dans un terminal Windows dont la page de code
  n'est pas toujours UTF-8. Les identifiants et les messages restent en
  français, simplement sans signes diacritiques.
- **Aucune donnée de marché n'est versionnée.** `backtest-smc/donnees/` et
  `backtest-smc/resultats/` sont ignorés : les séries se régénèrent avec
  `outils/generer_donnees.py`, les rapports avec la ligne de commande.

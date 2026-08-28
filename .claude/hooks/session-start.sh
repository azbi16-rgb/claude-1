#!/bin/bash
# Hook SessionStart : prépare l'environnement pour que les linters et les tests
# du dépôt soient utilisables dès le démarrage de la session.
#
# Ce dépôt contient un script PowerShell destiné à Windows. Pour pouvoir le
# valider depuis un conteneur Linux, on installe PowerShell : son parseur
# intégré sert à la fois de vérificateur de syntaxe et de socle aux tests.

set -euo pipefail

# Ne rien faire sur une machine locale : l'utilisateur y gère son propre
# environnement, et on ne veut pas installer de paquets système chez lui.
if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  echo "Environnement local détecté : le hook ne fait rien."
  exit 0
fi

cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/../..}"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  SUDO="sudo"
fi

# --- PowerShell -------------------------------------------------------------

if command -v pwsh >/dev/null 2>&1; then
  echo "PowerShell déjà présent : $(pwsh --version)"
else
  echo "Installation de PowerShell..."

  # Version d'Ubuntu du conteneur, avec 24.04 comme repli.
  UBUNTU_VERSION="24.04"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    UBUNTU_VERSION="${VERSION_ID:-24.04}"
  fi

  TMPDIR_HOOK="$(mktemp -d)"
  trap 'rm -rf "$TMPDIR_HOOK"' EXIT

  if curl -sSLf -o "$TMPDIR_HOOK/packages-microsoft-prod.deb" \
      "https://packages.microsoft.com/config/ubuntu/${UBUNTU_VERSION}/packages-microsoft-prod.deb"; then
    $SUDO dpkg -i "$TMPDIR_HOOK/packages-microsoft-prod.deb" >/dev/null 2>&1 || true
    # Des dépôts tiers peuvent être injoignables selon la politique réseau :
    # on ignore leurs avertissements tant que celui de Microsoft répond.
    $SUDO apt-get update -qq || true
    $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq powershell
    echo "PowerShell installé : $(pwsh --version)"
  else
    echo "AVERTISSEMENT : packages.microsoft.com est injoignable." >&2
    echo "Les tests PowerShell ne pourront pas s'exécuter dans cette session." >&2
  fi
fi

# --- Dépendances Python du backtest -----------------------------------------

# PyPI passe la politique réseau du conteneur, contrairement à PSGallery.
if [ -f backtest-smc/requirements.txt ]; then
  echo "Installation des dépendances Python..."
  if python3 -m pip install --quiet --disable-pip-version-check \
      -r backtest-smc/requirements.txt 2>/dev/null; then
    echo "Python prêt : $(python3 -c 'import pandas, numpy; print("pandas", pandas.__version__, "/ numpy", numpy.__version__)')"
  else
    echo "AVERTISSEMENT : installation des paquets Python impossible." >&2
    echo "Les tests du backtest ne pourront pas s'exécuter dans cette session." >&2
  fi
fi

# --- Linter Markdown --------------------------------------------------------

if [ -f package.json ]; then
  echo "Installation des dépendances npm..."
  npm install --no-audit --no-fund
fi

echo "Environnement prêt."
echo "  npm run lint         -> vérifie les fichiers Markdown"
echo "  npm test             -> syntaxe des scripts + logique de choix du modèle"
echo "  npm run test:python  -> tests du backtest SMC"

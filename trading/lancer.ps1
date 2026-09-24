#Requires -Version 5.1
<#
.SYNOPSIS
    Lance la station de trading sur ce PC et ouvre le navigateur.

.DESCRIPTION
    Au premier lancement : cree un environnement Python isole (.venv, dans ce
    dossier) et y installe les dependances. Ensuite : demarre le serveur local
    sur http://127.0.0.1:8765 et ouvre la page.

    Le serveur n'ecoute que sur 127.0.0.1 : il n'est pas joignable depuis le
    reseau. Fermez la fenetre PowerShell (ou Ctrl+C) pour l'arreter.

    Le script ne supprime rien et ne modifie aucune configuration systeme.

.PARAMETER Port
    Port local du serveur (8765 par defaut).

.PARAMETER SansNavigateur
    N'ouvre pas le navigateur automatiquement.

.EXAMPLE
    .\trading\lancer.ps1
#>

[CmdletBinding()]
param(
    [int]$Port = 8765,
    [switch]$SansNavigateur
)

$ErrorActionPreference = 'Stop'
$dossier = $PSScriptRoot
$venv = Join-Path $dossier '.venv'
$python = Join-Path (Join-Path $venv 'Scripts') 'python.exe'
$exigences = Join-Path $dossier 'requirements.txt'
$temoin = Join-Path $venv 'requirements.installed.txt'

function Write-Etape([string]$Message) {
    Write-Host "==> $Message" -ForegroundColor Cyan
}

# --- 1. Python ---------------------------------------------------------------

if (-not (Test-Path $python)) {
    Write-Etape 'Premier lancement : creation de l environnement Python'
    $lanceurPy = Get-Command py -ErrorAction SilentlyContinue
    $pythonSysteme = Get-Command python -ErrorAction SilentlyContinue
    if ($lanceurPy) {
        & py -3 -m venv $venv
    }
    elseif ($pythonSysteme) {
        & python -m venv $venv
    }
    else {
        throw ('Python 3.10+ est introuvable. Installez-le avec : ' +
               'winget install --id Python.Python.3.12 -e ; puis relancez ce script.')
    }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $python)) {
        throw "Echec de la creation de l environnement Python dans $venv"
    }
}

& $python -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)'
if ($LASTEXITCODE -ne 0) {
    throw 'Python 3.10 ou plus recent est requis.'
}

# --- 2. Dependances (reinstallees seulement si requirements.txt a change) ----

$attendu = Get-Content -Raw $exigences
$installe = if (Test-Path $temoin) { Get-Content -Raw $temoin } else { '' }
if ($attendu -ne $installe) {
    Write-Etape 'Installation des dependances (une minute environ)'
    & $python -m pip install --upgrade --quiet pip
    & $python -m pip install --quiet -r $exigences
    if ($LASTEXITCODE -ne 0) {
        throw 'Echec de pip install. Verifiez la connexion Internet.'
    }
    Set-Content -Path $temoin -Value $attendu -NoNewline
}

# --- 3. Rappel de configuration ---------------------------------------------

if ($env:TRADING_REEL -eq '1') {
    Write-Host 'MODE REEL ACTIVE : les ordres crypto confirmes seront envoyes a' `
        "$(if ($env:CCXT_PLATEFORME) { $env:CCXT_PLATEFORME } else { 'binance' })." -ForegroundColor Red
}
else {
    Write-Host 'Mode papier uniquement (argent fictif).' -ForegroundColor Green
}

# --- 4. Serveur ---------------------------------------------------------------

$url = "http://127.0.0.1:$Port"
Write-Etape "Demarrage du serveur : $url  (Ctrl+C pour arreter)"
if (-not $SansNavigateur) {
    # Ouverture differee : le serveur a besoin de quelques secondes pour demarrer.
    Start-Job -ScriptBlock { param($u) Start-Sleep -Seconds 4; Start-Process $u } -ArgumentList $url | Out-Null
}

Push-Location $dossier
try {
    & $python -m uvicorn app.main:creer_app --factory --host 127.0.0.1 --port $Port
    if ($LASTEXITCODE -ne 0) {
        throw "Le serveur s est arrete avec le code $LASTEXITCODE (port $Port deja utilise ?)."
    }
}
finally {
    Pop-Location
}

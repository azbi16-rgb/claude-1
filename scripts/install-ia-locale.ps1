#Requires -Version 5.1
<#
.SYNOPSIS
    Installe une IA locale (Ollama + modele Qwen3) sur Windows.

.DESCRIPTION
    Detecte la VRAM du GPU, choisit le modele et la taille de contexte en
    consequence, installe Ollama, telecharge le modele, le teste, puis verifie
    que l'inference tourne bien sur le GPU et non sur le processeur.

    Le script s'arrete a la premiere erreur au lieu de la contourner. Il ne
    supprime aucun fichier et ne modifie qu'une seule variable d'environnement
    utilisateur : OLLAMA_CONTEXT_LENGTH.

.PARAMETER DryRun
    Affiche ce qui serait fait sans rien installer ni telecharger.

.PARAMETER SkipLMStudio
    N'installe pas LM Studio.

.PARAMETER Model
    Force un modele precis et court-circuite la detection automatique.

.EXAMPLE
    .\install-ia-locale.ps1 -DryRun
    .\install-ia-locale.ps1
    .\install-ia-locale.ps1 -Model qwen3:4b -SkipLMStudio
#>

[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$SkipLMStudio,
    [string]$Model
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- affichage --

function Write-Step { param([string]$m) Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Write-Ok   { param([string]$m) Write-Host "  [OK]  $m" -ForegroundColor Green }
function Write-Note { param([string]$m) Write-Host "  [i]   $m" -ForegroundColor Gray }
function Write-Warn { param([string]$m) Write-Host "  [!]   $m" -ForegroundColor Yellow }

function Stop-Script {
    param([string]$m)
    Write-Host "`n  [ECHEC] $m" -ForegroundColor Red
    Write-Host "  Le script s'arrete ici volontairement. Rien n'a ete supprime.`n" -ForegroundColor Red
    exit 1
}

function Update-PathFromRegistry {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = ($machine, $user | Where-Object { $_ }) -join ';'
}

# ------------------------------------------------------------------ etape 1 --

Write-Step 'Etape 1/8 : verification des prerequis'

if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Stop-Script 'winget est introuvable. Installez "App Installer" depuis le Microsoft Store, puis relancez.'
}
Write-Ok "winget present ($(winget --version))"

if ($DryRun) { Write-Warn 'Mode simulation : aucune installation ne sera reellement effectuee.' }

# ------------------------------------------------------------------ etape 2 --

Write-Step 'Etape 2/8 : detection du GPU'

$gpuName = 'aucun GPU NVIDIA detecte'
$vramMB  = 0

$smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
if (-not $smi) {
    $fallback = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (Test-Path $fallback) { $smi = Get-Command $fallback }
}

if ($smi) {
    try {
        $raw = & $smi.Source --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
        $line = ($raw | Select-Object -First 1)
        if ($line) {
            $parts = $line -split ','
            $gpuName = $parts[0].Trim()
            $vramMB  = [int]($parts[1].Trim())
            Write-Ok "$gpuName - $vramMB Mo de VRAM"
        }
    }
    catch {
        Write-Warn "nvidia-smi a echoue : $($_.Exception.Message)"
    }
}
else {
    Write-Warn 'nvidia-smi introuvable : soit le pilote NVIDIA est absent, soit la machine n a pas de GPU NVIDIA.'
    Write-Note 'Le script continue et choisira une configuration adaptee au processeur seul.'
}

# ------------------------------------------------------------------ etape 3 --

Write-Step 'Etape 3/8 : choix du modele et du contexte'

# Budget VRAM = poids du modele + cache KV + ~500 Mo reserves par Windows.
# Les seuils ci-dessous laissent cette marge.
if ($Model) {
    $chosen = $Model
    $ctx    = if ($vramMB -ge 7000) { 8192 } else { 4096 }
    Write-Note "Modele impose par -Model : $chosen"
}
elseif ($vramMB -ge 7000) { $chosen = 'qwen3:8b'; $ctx = 8192 }
elseif ($vramMB -ge 5500) { $chosen = 'qwen3:8b'; $ctx = 4096 }
elseif ($vramMB -ge 3500) { $chosen = 'qwen3:4b'; $ctx = 8192 }
else                      { $chosen = 'qwen3:4b'; $ctx = 4096 }

Write-Ok "Modele  : $chosen"
Write-Ok "Contexte: $ctx tokens"

if ($vramMB -gt 0 -and $vramMB -lt 5500 -and $chosen -eq 'qwen3:8b') {
    Write-Warn "$vramMB Mo de VRAM pour un modele 8B : le debordement sur le processeur est probable."
}

# ------------------------------------------------------------------ etape 4 --

Write-Step 'Etape 4/8 : configuration de OLLAMA_CONTEXT_LENGTH'

$existant = [Environment]::GetEnvironmentVariable('OLLAMA_CONTEXT_LENGTH', 'User')
if ($existant) { Write-Note "Valeur actuelle : $existant" }

if ($DryRun) {
    Write-Note "(simulation) OLLAMA_CONTEXT_LENGTH = $ctx"
}
else {
    [Environment]::SetEnvironmentVariable('OLLAMA_CONTEXT_LENGTH', "$ctx", 'User')
    $env:OLLAMA_CONTEXT_LENGTH = "$ctx"
    Write-Ok "OLLAMA_CONTEXT_LENGTH = $ctx (portee utilisateur)"
}

if (Get-Process -Name 'ollama*' -ErrorAction SilentlyContinue) {
    Write-Warn 'Ollama tourne deja : quittez-le depuis la zone de notification puis relancez ce script,'
    Write-Warn 'sinon la nouvelle taille de contexte ne sera pas prise en compte.'
}

# ------------------------------------------------------------------ etape 5 --

function Install-Package {
    param([string]$Id, [string]$Nom)

    Write-Note "Installation de $Nom ($Id)"
    if ($DryRun) { Write-Note "(simulation) winget install --id $Id"; return }

    winget install --id $Id --accept-package-agreements --accept-source-agreements
    $code = $LASTEXITCODE

    switch ($code) {
        0           { Write-Ok "$Nom installe" }
        -1978335189 { Write-Ok "$Nom deja a jour, rien a faire" }   # 0x8A15002B
        -1978335135 { Write-Ok "$Nom deja installe" }               # 0x8A150061
        default     { Stop-Script "winget a renvoye le code $code pour $Id" }
    }
}

Write-Step 'Etape 5/8 : installation d Ollama'
Install-Package -Id 'Ollama.Ollama' -Nom 'Ollama'

Update-PathFromRegistry

if (-not $DryRun) {
    if (-not (Get-Command ollama -ErrorAction SilentlyContinue)) {
        $local = Join-Path $env:LOCALAPPDATA 'Programs\Ollama'
        if (Test-Path (Join-Path $local 'ollama.exe')) {
            $env:Path = "$env:Path;$local"
            Write-Note "ollama.exe trouve dans $local, ajoute au PATH de cette session"
        }
        else {
            Stop-Script 'ollama est introuvable apres installation. Ouvrez un nouveau terminal et relancez le script.'
        }
    }
    Write-Ok "ollama repond : $(ollama --version 2>&1 | Select-Object -First 1)"
}

# ------------------------------------------------------------------ etape 6 --

Write-Step "Etape 6/8 : telechargement du modele $chosen"
Write-Note 'Plusieurs gigaoctets : cette etape peut etre longue.'

if ($DryRun) {
    Write-Note "(simulation) ollama pull $chosen"
}
else {
    ollama pull $chosen
    if ($LASTEXITCODE -ne 0) { Stop-Script "ollama pull $chosen a echoue (code $LASTEXITCODE)" }
    Write-Ok "Modele $chosen telecharge"
}

# ------------------------------------------------------------------ etape 7 --

Write-Step 'Etape 7/8 : test reel et verification GPU'

if ($DryRun) {
    Write-Note "(simulation) ollama run $chosen ... puis ollama ps"
}
else {
    Write-Note 'Reponse du modele :'
    ollama run $chosen 'Reponds en une seule phrase en francais : qui es-tu ?'
    if ($LASTEXITCODE -ne 0) { Stop-Script "ollama run a echoue (code $LASTEXITCODE)" }

    Write-Host ''
    Write-Note 'Repartition processeur / carte graphique :'
    $ps = ollama ps 2>&1
    $ps | ForEach-Object { Write-Host "        $_" }

    if ($ps -match '100%\s*GPU') {
        Write-Ok 'Le modele tourne entierement sur le GPU.'
    }
    elseif ($ps -match 'CPU') {
        Write-Warn 'Le modele deborde sur le processeur : les performances seront degradees.'
        Write-Warn "Correctif : relancez avec un contexte plus faible, ou -Model qwen3:4b"
    }
    else {
        Write-Note 'Modele deja decharge de la memoire. Relancez "ollama ps" juste apres une requete.'
    }
}

# ------------------------------------------------------------------ etape 8 --

Write-Step 'Etape 8/8 : interface graphique'

if ($SkipLMStudio) {
    Write-Note 'LM Studio ignore (-SkipLMStudio)'
}
else {
    Install-Package -Id 'ElementLabs.LMStudio' -Nom 'LM Studio'
    Write-Note 'LM Studio gere sa propre bibliotheque : les modeles Ollama n y apparaitront pas.'
}

# ------------------------------------------------------------------- bilan --

Write-Step 'Bilan'
Write-Host "  GPU      : $gpuName"
Write-Host "  VRAM     : $(if ($vramMB) { "$vramMB Mo" } else { 'non detectee' })"
Write-Host "  Modele   : $chosen"
Write-Host "  Contexte : $ctx tokens"
Write-Host ''
Write-Host '  Pour discuter avec le modele :' -ForegroundColor Cyan
Write-Host "      ollama run $chosen"
Write-Host ''
Write-Host '  Pour verifier la repartition CPU/GPU pendant une conversation :' -ForegroundColor Cyan
Write-Host '      ollama ps'
Write-Host ''

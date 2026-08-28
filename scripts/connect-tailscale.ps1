#Requires -Version 5.1
<#
.SYNOPSIS
    Relie ce PC Windows a un autre PC via Tailscale.

.DESCRIPTION
    Installe Tailscale, connecte la machine au tailnet, liste les machines
    visibles, puis PROUVE que la liaison chiffree fonctionne avec
    "tailscale ping". Option -ShareOllama : rend l IA locale accessible depuis
    l autre PC, en n exposant Ollama que sur l interface Tailscale.

    Deux garanties, verifiees par scripts/tests/run-tests.ps1 :
      - le script ne supprime rien et ne desinstalle rien ;
      - la seule configuration systeme qu il modifie est la variable
        utilisateur OLLAMA_HOST, et uniquement avec -ShareOllama.

    Il s arrete a la premiere erreur au lieu de la contourner.

.PARAMETER Machine
    Nom, nom complet ou adresse Tailscale de l autre PC. Le script verifie la
    liaison avec lui. Sans ce parametre, il se contente de lister les machines.

.PARAMETER AuthKey
    Cle d authentification (tskey-auth-...) pour connecter la machine sans
    ouvrir de navigateur. A generer dans la console d administration Tailscale.
    Elle n est jamais affichee ni ecrite dans un fichier.

.PARAMETER ShareOllama
    Publie Ollama sur l adresse Tailscale de ce PC pour que l autre machine
    puisse utiliser le modele local.

.PARAMETER DryRun
    Simulation : seules les commandes de lecture sont executees. Rien n est
    installe, aucune connexion n est etablie, aucune variable n est modifiee.

.EXAMPLE
    .\connect-tailscale.ps1 -DryRun
    .\connect-tailscale.ps1
    .\connect-tailscale.ps1 -Machine pc-bureau
    .\connect-tailscale.ps1 -Machine pc-bureau -ShareOllama
#>

[CmdletBinding()]
param(
    [string]$Machine,
    [string]$AuthKey,
    [switch]$ShareOllama,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# Port d ecoute d Ollama. Fixe : c est celui que tous ses clients supposent.
$PortOllama = 11434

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
    $portee0 = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $portee1 = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = ($portee0, $portee1 | Where-Object { $_ }) -join ';'
}

# ------------------------------------------------------------------- outils --

function Find-Tailscale {
    <# Renvoie le chemin de tailscale.exe, ou $null s il est introuvable. #>
    $cmd = Get-Command tailscale -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if (-not $base) { continue }
        $candidat = Join-Path (Join-Path $base 'Tailscale') 'tailscale.exe'
        if (Test-Path $candidat) { return $candidat }
    }
    return $null
}

function Get-TailscaleStatus {
    <#
        Interroge le service local et renvoie l objet decrit par la
        bibliotheque. "tailscale status" sort en code 1 quand le tailnet est
        arrete alors que le JSON, lui, reste valide : on ignore donc le code de
        sortie et on ne juge que du contenu.
    #>
    param([Parameter(Mandatory)][string]$Exe)

    $sortie = & $Exe status --json 2>$null
    ConvertFrom-TailscaleStatus -Json (@($sortie) -join "`n")
}

function Invoke-Tailscale {
    <#
        Execute tailscale.exe et renvoie sa sortie, messages d erreur compris.
        La preference d erreur est relachee le temps de l appel : sous
        PowerShell 5.1, rediriger la sortie d erreur d un programme externe
        vers la sortie standard alors que $ErrorActionPreference vaut 'Stop'
        declenche une erreur terminante (NativeCommandError) qui masquerait le
        message reel, justement dans le cas ou on en a besoin.
    #>
    param(
        [Parameter(Mandatory)][string]$Exe,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $ancienne = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $sortie = & $Exe @Arguments 2>&1
        return @($sortie | ForEach-Object { "$_" })
    }
    finally {
        $ErrorActionPreference = $ancienne
    }
}

function Test-Administrateur {
    <#
        $true ou $false sous Windows, $null ailleurs : la question n a pas de
        sens hors Windows, et le simulateur des tests tourne sous Linux.
    #>
    try {
        $identite = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($identite)).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch {
        return $null
    }
}

# La regle de correspondance nom -> machine vit dans scripts/lib pour rester
# testable sans Tailscale installe.
. (Join-Path $PSScriptRoot 'lib/Resolve-TailscalePeer.ps1')

# ------------------------------------------------------------------ etape 1 --

Write-Step 'Etape 1/7 : recherche de Tailscale'

if ($DryRun) { Write-Warn 'Mode simulation : rien ne sera installe, connecte ni modifie.' }

$ts = Find-Tailscale
if ($ts) { Write-Ok "tailscale.exe trouve : $ts" }
else     { Write-Note 'Tailscale n est pas encore installe sur ce PC.' }

if ((Test-Administrateur) -eq $false) {
    Write-Warn 'PowerShell n est pas lance en administrateur.'
    Write-Warn 'L installation et "tailscale up" peuvent echouer sur "Access denied".'
}

# ------------------------------------------------------------------ etape 2 --

Write-Step 'Etape 2/7 : installation de Tailscale'

if ($ts) {
    Write-Ok 'Deja installe, rien a faire.'
}
elseif ($DryRun) {
    Write-Note '(simulation) winget install --id tailscale.tailscale'
}
else {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Stop-Script 'winget est introuvable. Installez "App Installer" depuis le Microsoft Store, puis relancez.'
    }
    Write-Note 'Installation de Tailscale (tailscale.tailscale)'

    winget install --id tailscale.tailscale --accept-package-agreements --accept-source-agreements
    $code = $LASTEXITCODE

    switch ($code) {
        0           { Write-Ok 'Tailscale installe' }
        -1978335189 { Write-Ok 'Tailscale deja a jour, rien a faire' }   # 0x8A15002B
        -1978335135 { Write-Ok 'Tailscale deja installe' }               # 0x8A150061
        default     { Stop-Script "winget a renvoye le code $code pour tailscale.tailscale" }
    }

    Update-PathFromRegistry
    $ts = Find-Tailscale
    if (-not $ts) {
        Stop-Script 'tailscale.exe est introuvable apres installation. Ouvrez un nouveau terminal et relancez le script.'
    }
    Write-Ok "tailscale.exe : $ts"
}

# En simulation sans Tailscale installe, il n y a plus rien a interroger.
$simulationSeule = ($DryRun -and -not $ts)

# ------------------------------------------------------------------ etape 3 --

Write-Step 'Etape 3/7 : etat du service'

$etat = $null
if ($simulationSeule) {
    Write-Note '(simulation) tailscale version, puis tailscale status --json'
}
else {
    Write-Ok "Version : $(& $ts version 2>$null | Select-Object -First 1)"
    try { $etat = Get-TailscaleStatus -Exe $ts }
    catch { Stop-Script "$($_.Exception.Message)" }
    Write-Note "Etat du tailnet : $($etat.Etat)"
}

# ------------------------------------------------------------------ etape 4 --

Write-Step 'Etape 4/7 : connexion au tailnet'

if ($simulationSeule) {
    Write-Note '(simulation) tailscale up'
}
elseif ($etat.Connecte) {
    Write-Ok 'Ce PC est deja connecte au tailnet.'
}
elseif ($DryRun) {
    Write-Note "(simulation) tailscale up  (etat actuel : $($etat.Etat))"
}
else {
    $parametresUp = @('up')
    if ($AuthKey) {
        $parametresUp += @('--authkey', $AuthKey)
        Write-Note 'Connexion par cle d authentification (la cle n est pas affichee).'
    }
    else {
        Write-Note 'Un navigateur va s ouvrir.'
        Write-Warn 'Connectez-vous avec LE MEME compte que sur l autre PC : deux comptes = deux reseaux separes.'
    }

    & $ts @parametresUp
    if ($LASTEXITCODE -ne 0) {
        Stop-Script "tailscale up a echoue (code $LASTEXITCODE). Relancez PowerShell en administrateur, ou connectez-vous depuis l icone Tailscale."
    }

    # Verification plutot que confiance : on redemande l etat au service.
    try { $etat = Get-TailscaleStatus -Exe $ts }
    catch { Stop-Script "$($_.Exception.Message)" }

    if (-not $etat.Connecte) {
        Stop-Script "connexion incomplete : le service repond '$($etat.Etat)' au lieu de 'Running'."
    }
    Write-Ok 'Connecte au tailnet.'
}

# ------------------------------------------------------------------ etape 5 --

Write-Step 'Etape 5/7 : identite de ce PC sur le tailnet'

$moi = $null
if (-not $etat) {
    Write-Note '(simulation) tailscale ip -4'
}
elseif ($DryRun -and -not $etat.Connecte) {
    Write-Note '(simulation) ce PC recevrait son adresse Tailscale apres "tailscale up".'
}
else {
    $moi = $etat.Moi
    if (-not $moi -or -not $moi.IP) {
        Stop-Script 'ce PC n a pas encore d adresse Tailscale. Terminez la connexion depuis l icone Tailscale, puis relancez.'
    }
    Write-Ok "Nom sur le tailnet : $($moi.Nom)"
    Write-Ok "Adresse Tailscale  : $($moi.IP)"
    Write-Note "L autre PC vous joint a cette adresse, ou par le nom $($moi.Nom) si MagicDNS est actif."
}

# ------------------------------------------------------------------ etape 6 --

Write-Step 'Etape 6/7 : machines visibles et test de la liaison'

$cible = $null
if ($simulationSeule) {
    Write-Note '(simulation) tailscale status, puis tailscale ping <machine>'
}
elseif ($etat.Machines.Count -eq 0) {
    Write-Warn 'Aucune autre machine dans ce tailnet.'
    Write-Note 'Sur l autre PC : installez Tailscale et connectez-vous avec LE MEME compte, puis relancez ce script.'
    if ($Machine) {
        if ($DryRun) { Write-Note "(simulation) '$Machine' serait recherchee ici, une fois l autre PC connecte." }
        else { Stop-Script "impossible de joindre '$Machine' : ce tailnet ne contient que ce PC." }
    }
}
else {
    Write-Note "$($etat.Machines.Count) autre(s) machine(s) :"
    Write-Host ("        {0,-24} {1,-16} {2,-10} {3}" -f 'NOM', 'ADRESSE', 'SYSTEME', 'ETAT')
    foreach ($m in $etat.Machines) {
        $presence = if ($m.EnLigne) { 'en ligne' } else { 'hors ligne' }
        $adresse  = if ($m.IP) { $m.IP } else { '(pas d IPv4)' }
        Write-Host ("        {0,-24} {1,-16} {2,-10} {3}" -f $m.Nom, $adresse, $m.OS, $presence)
    }

    if (-not $Machine) {
        Write-Note 'Relancez avec -Machine <nom> pour tester la liaison avec l une d elles.'
    }
    else {
        try { $cible = Resolve-TailscalePeer -Machines $etat.Machines -Nom $Machine }
        catch { Stop-Script "$($_.Exception.Message)" }

        if (-not $cible.IP) {
            Stop-Script "aucune adresse IPv4 pour $($cible.Nom) : impossible de tester la liaison."
        }

        Write-Ok "Machine visee : $($cible.Nom) ($($cible.IP))"
        if (-not $cible.EnLigne) {
            Write-Warn 'Tailscale la signale hors ligne : elle est probablement eteinte ou en veille.'
        }

        if ($DryRun) {
            Write-Note "(simulation) tailscale ping $($cible.IP)"
        }
        else {
            Write-Note 'Test de la liaison chiffree (tailscale ping) :'
            $pong = Invoke-Tailscale -Exe $ts -Arguments @('ping', $cible.IP)
            $pong | ForEach-Object { Write-Host "        $_" }

            if ($pong -match 'pong') {
                if ($pong -match 'via DERP') {
                    Write-Ok 'Liaison etablie, mais relayee par un serveur DERP.'
                    Write-Warn 'Le trafic reste chiffre de bout en bout ; la latence est simplement plus elevee.'
                    Write-Note 'Diagnostic du NAT : tailscale netcheck'
                }
                else {
                    Write-Ok 'Liaison directe entre les deux PC : c est le meilleur cas.'
                }
            }
            else {
                Stop-Script "aucune reponse de $($cible.Nom). Verifiez qu il est allume, connecte au meme compte, et que Tailscale y tourne."
            }
        }
    }
}

# ------------------------------------------------------------------ etape 7 --

Write-Step 'Etape 7/7 : partage de l IA locale'

if (-not $ShareOllama) {
    Write-Note 'Option -ShareOllama absente : Ollama reste accessible depuis ce PC uniquement.'
}
elseif (-not $moi) {
    Write-Note "(simulation) OLLAMA_HOST = <adresse Tailscale>:$PortOllama"
}
else {
    # On lie Ollama a la SEULE adresse Tailscale, pas a 0.0.0.0 : le modele
    # reste invisible depuis le reseau local et depuis un Wi-Fi public.
    $adresse = "$($moi.IP):$PortOllama"

    if ($DryRun) {
        Write-Note "(simulation) OLLAMA_HOST = $adresse"
    }
    else {
        $ancien = [Environment]::GetEnvironmentVariable('OLLAMA_HOST', 'User')
        if ($ancien) { Write-Note "Valeur actuelle : $ancien" }

        [Environment]::SetEnvironmentVariable('OLLAMA_HOST', $adresse, 'User')
        $env:OLLAMA_HOST = $adresse
        Write-Ok "OLLAMA_HOST = $adresse (portee utilisateur)"
        Write-Warn 'Quittez Ollama par la zone de notification puis relancez-le : la variable est lue au demarrage.'

        # Verification locale : prouve seulement qu Ollama ecoute sur la bonne
        # adresse. Le test depuis l autre PC, lui, traverse le pare-feu.
        try {
            $reponse = Invoke-WebRequest -Uri "http://$adresse/api/tags" -TimeoutSec 5 -UseBasicParsing
            if ($reponse.StatusCode -eq 200) { Write-Ok "Ollama ecoute deja sur $adresse" }
        }
        catch {
            Write-Note "Ollama ne repond pas encore sur $adresse : normal tant qu il n a pas ete relance."
        }

        Write-Note "Depuis l autre PC : curl http://$adresse/api/tags"
        Write-Note 'Sans reponse la-bas, il manque une regle de pare-feu entrante : voir TAILSCALE.md.'
        Write-Warn 'Ollama n a aucun mot de passe : toute machine de votre tailnet pourra utiliser ce modele.'
    }
}

# ------------------------------------------------------------------- bilan --

Write-Step 'Bilan'

if ($simulationSeule) {
    Write-Host '  Simulation terminee : Tailscale absent, aucune commande reelle executee.'
}
else {
    if ($moi) {
        Write-Host "  Ce PC    : $($moi.Nom) - $($moi.IP)"
    }
    if ($cible) {
        Write-Host "  Autre PC : $($cible.Nom) - $($cible.IP)"
    }
    Write-Host "  Partage Ollama : $(if ($ShareOllama) { 'oui' } else { 'non' })"
}

Write-Host ''
Write-Host '  Machines du reseau prive :' -ForegroundColor Cyan
Write-Host '      tailscale status'
Write-Host ''
Write-Host '  Verifier une liaison a tout moment :' -ForegroundColor Cyan
Write-Host '      tailscale ping <nom-de-la-machine>'
Write-Host ''
Write-Host '  Bureau a distance sur l autre PC :' -ForegroundColor Cyan
Write-Host '      mstsc /v:<adresse-100.x>'
Write-Host ''
Write-Host '  Guide complet : TAILSCALE.md' -ForegroundColor Cyan
Write-Host ''

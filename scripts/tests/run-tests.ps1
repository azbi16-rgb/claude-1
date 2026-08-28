#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Tests du depot : syntaxe des scripts, regles metier, garde-fous.

.DESCRIPTION
    Volontairement sans dependance externe (pas de Pester, pas de module a
    telecharger) : tout repose sur le parseur integre a PowerShell. Le script
    fonctionne donc aussi bien sous Windows que dans un conteneur Linux.

    Code de sortie 0 si tout passe, 1 sinon.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$script:Passed = 0
$script:Failed = 0

function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Passed++
        Write-Host "  [PASS] $Name" -ForegroundColor Green
    }
    catch {
        $script:Failed++
        Write-Host "  [FAIL] $Name" -ForegroundColor Red
        Write-Host "         $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if ($Expected -ne $Actual) {
        throw "attendu <$Expected>, obtenu <$Actual>. $Message"
    }
}

function Assert-Throws {
    param([scriptblock]$Body, [string]$Pattern)
    try {
        & $Body | Out-Null
    }
    catch {
        if ($_.Exception.Message -notmatch $Pattern) {
            throw "erreur levee, mais message inattendu : $($_.Exception.Message)"
        }
        return
    }
    throw "aucune erreur levee alors que le cas est invalide"
}

function Get-LineNumber {
    param([string]$Text, [int]$Index)
    ($Text.Substring(0, $Index) -split "`n").Count
}

function Get-CodeSansCommentaires {
    <#
        Renvoie le code d un script prive de ses commentaires, via le
        tokenizer de PowerShell : un motif interdit dans le code ne doit pas
        etre confondu avec le meme motif cite dans une explication.
    #>
    param([string]$Text)
    $jetons = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$jetons, [ref]$null)
    (@($jetons) | Where-Object { $_.Kind -ne 'Comment' } | ForEach-Object { $_.Text }) -join ' '
}

# ------------------------------------------- 1. syntaxe de tous les scripts --

Write-Host "`nSyntaxe des scripts PowerShell" -ForegroundColor Cyan

$scripts = Get-ChildItem -Path $repo -Filter '*.ps1' -Recurse -File
if (-not $scripts) { throw "aucun script .ps1 trouve sous $repo" }

foreach ($f in $scripts) {
    $rel = [IO.Path]::GetRelativePath($repo, $f.FullName)
    Test-Case "syntaxe : $rel" {
        $errs = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile(
            $f.FullName, [ref]$null, [ref]$errs)
        if ($errs -and $errs.Count -gt 0) {
            throw ($errs | ForEach-Object {
                "ligne $($_.Extent.StartLineNumber) : $($_.Message)"
            }) -join ' | '
        }
    }
}

# ------------------------------------------------- 2. jeu de caracteres ASCII --

Write-Host "`nLes fichiers .ps1 restent en ASCII pur" -ForegroundColor Cyan
Write-Host "  (ils sont executes par powershell.exe 5.1, dont l encodage par defaut n est pas UTF-8)" -ForegroundColor DarkGray

foreach ($f in $scripts) {
    $rel = [IO.Path]::GetRelativePath($repo, $f.FullName)
    Test-Case "ASCII : $rel" {
        $contenu = Get-Content -Raw -Path $f.FullName
        $m = [regex]::Match($contenu, '[^\x00-\x7F]')
        if ($m.Success) {
            throw "caractere non ASCII ligne $(Get-LineNumber $contenu $m.Index) : '$($m.Value)'"
        }
    }
}

# ------------------------------------------------ 3. logique de choix VRAM --

Write-Host "`nChoix du modele selon la VRAM" -ForegroundColor Cyan

. (Join-Path $repo 'scripts/lib/Select-LocalModel.ps1')

$cas = @(
    @{ Vram = 24576; Model = 'qwen3:8b'; Context = 8192; Nom = 'RTX 4090 (24 Go)' }
    @{ Vram = 8192;  Model = 'qwen3:8b'; Context = 8192; Nom = 'RTX 3070 (8 Go)' }
    @{ Vram = 7000;  Model = 'qwen3:8b'; Context = 8192; Nom = 'palier haut exact' }
    @{ Vram = 6144;  Model = 'qwen3:8b'; Context = 4096; Nom = 'RTX 2060 / 1660 Ti (6 Go)' }
    @{ Vram = 5500;  Model = 'qwen3:8b'; Context = 4096; Nom = 'palier median exact' }
    @{ Vram = 4096;  Model = 'qwen3:4b'; Context = 8192; Nom = 'GTX 1650 (4 Go)' }
    @{ Vram = 3500;  Model = 'qwen3:4b'; Context = 8192; Nom = 'palier bas exact' }
    @{ Vram = 2048;  Model = 'qwen3:4b'; Context = 4096; Nom = 'GPU trop petit' }
    @{ Vram = 0;     Model = 'qwen3:4b'; Context = 4096; Nom = 'aucun GPU' }
)

foreach ($c in $cas) {
    Test-Case "$($c.Nom) -> $($c.Model) / $($c.Context)" {
        $r = Select-LocalModel -VramMB $c.Vram
        Assert-Equal $c.Model $r.Model 'mauvais modele'
        Assert-Equal $c.Context $r.Context 'mauvais contexte'
        if ([string]::IsNullOrWhiteSpace($r.Reason)) { throw 'raison vide' }
    }
}

Test-Case 'une VRAM negative est refusee' {
    try {
        Select-LocalModel -VramMB -1 | Out-Null
        throw 'aucune erreur levee alors que la valeur est invalide'
    }
    catch [System.Management.Automation.ParameterBindingException] {
        # comportement attendu
    }
}

# ------------------------------- 4. lecture du statut et machines Tailscale --

Write-Host "`nLecture du statut Tailscale" -ForegroundColor Cyan

. (Join-Path $repo 'scripts/lib/Resolve-TailscalePeer.ps1')

# Extrait reel de "tailscale status --json", reduit aux champs utilises :
# un dictionnaire Peer indexe par cle de noeud, des DNSName termines par un
# point, et deux adresses par machine dont une seule en IPv4.
$statutJson = @'
{
  "Version": "1.78.1",
  "BackendState": "Running",
  "MagicDNSSuffix": "tail1a2b.ts.net",
  "Self": {
    "HostName": "dell-g5", "DNSName": "dell-g5.tail1a2b.ts.net.", "OS": "windows",
    "TailscaleIPs": ["100.101.102.103", "fd7a:115c:a1e0::1"], "Online": true
  },
  "Peer": {
    "nodekey:aaa": {
      "HostName": "pc-bureau", "DNSName": "pc-bureau.tail1a2b.ts.net.", "OS": "windows",
      "TailscaleIPs": ["100.64.10.20", "fd7a:115c:a1e0::2"], "Online": true
    },
    "nodekey:bbb": {
      "HostName": "pc-salon", "DNSName": "pc-salon.tail1a2b.ts.net.", "OS": "linux",
      "TailscaleIPs": ["100.64.30.40"], "Online": false
    },
    "nodekey:ccc": {
      "HostName": "telephone", "DNSName": "telephone.tail1a2b.ts.net.", "OS": "android",
      "TailscaleIPs": ["100.64.50.60"], "Online": true
    }
  }
}
'@

$statut = ConvertFrom-TailscaleStatus -Json $statutJson

Test-Case 'l etat Running vaut connecte' {
    Assert-Equal 'Running' $statut.Etat 'mauvais etat'
    Assert-Equal $true $statut.Connecte 'devrait etre connecte'
}

Test-Case 'cette machine est identifiee, IPv4 retenue et IPv6 ignoree' {
    Assert-Equal 'dell-g5' $statut.Moi.Nom 'mauvais nom'
    Assert-Equal '100.101.102.103' $statut.Moi.IP 'mauvaise adresse'
}

Test-Case 'les autres machines sont listees, triees, sans cette machine-ci' {
    Assert-Equal 3 $statut.Machines.Count 'mauvais nombre de machines'
    Assert-Equal 'pc-bureau' $statut.Machines[0].Nom 'liste non triee'
    if ($statut.Machines.Nom -contains 'dell-g5') { throw 'cette machine ne doit pas figurer parmi les autres' }
}

Test-Case 'le point final du nom complet est retire' {
    Assert-Equal 'pc-bureau.tail1a2b.ts.net' $statut.Machines[0].NomComplet 'point final non retire'
}

Test-Case 'une machine eteinte est signalee hors ligne' {
    $salon = $statut.Machines | Where-Object { $_.Nom -eq 'pc-salon' }
    Assert-Equal $false $salon.EnLigne 'devrait etre hors ligne'
    Assert-Equal 'linux' $salon.OS 'mauvais systeme'
}

Test-Case 'un tailnet sans autre machine ne casse rien' {
    $seul = ConvertFrom-TailscaleStatus -Json '{"BackendState":"NeedsLogin","Self":{"HostName":"dell-g5","TailscaleIPs":[]}}'
    Assert-Equal 'NeedsLogin' $seul.Etat 'mauvais etat'
    Assert-Equal $false $seul.Connecte 'ne doit pas etre connecte'
    Assert-Equal 0 $seul.Machines.Count 'la liste devrait etre vide'
    Assert-Equal $null $seul.Moi.IP 'aucune adresse attendue'
}

Test-Case 'une sortie vide est refusee explicitement' {
    Assert-Throws { ConvertFrom-TailscaleStatus -Json '   ' } 'sortie vide'
}

Test-Case 'une sortie illisible est refusee explicitement' {
    Assert-Throws { ConvertFrom-TailscaleStatus -Json '{pas du json' } 'illisible'
}

Write-Host "`nDesignation d une machine du tailnet" -ForegroundColor Cyan

$machines = $statut.Machines

$designations = @(
    @{ Entree = 'pc-bureau';                        Attendu = 'pc-bureau'; Nom = 'nom court' }
    @{ Entree = 'PC-BUREAU';                        Attendu = 'pc-bureau'; Nom = 'nom court, casse differente' }
    @{ Entree = '100.64.30.40';                     Attendu = 'pc-salon';  Nom = 'adresse Tailscale' }
    @{ Entree = 'pc-salon.tail1a2b.ts.net';         Attendu = 'pc-salon';  Nom = 'nom complet' }
    @{ Entree = 'pc-salon.tail1a2b.ts.net.';        Attendu = 'pc-salon';  Nom = 'nom complet avec point final' }
    @{ Entree = 'salon';                            Attendu = 'pc-salon';  Nom = 'fragment sans ambiguite' }
    @{ Entree = '  telephone  ';                    Attendu = 'telephone'; Nom = 'espaces autour du nom' }
)

foreach ($d in $designations) {
    Test-Case "$($d.Nom) : '$($d.Entree)' -> $($d.Attendu)" {
        $r = Resolve-TailscalePeer -Machines $machines -Nom $d.Entree
        Assert-Equal $d.Attendu $r.Nom 'mauvaise machine designee'
    }
}

Test-Case 'un fragment ambigu leve une erreur au lieu de choisir' {
    Assert-Throws { Resolve-TailscalePeer -Machines $machines -Nom 'pc' } 'plusieurs machines'
}

Test-Case 'une machine inconnue leve une erreur qui liste les machines connues' {
    Assert-Throws { Resolve-TailscalePeer -Machines $machines -Nom 'imprimante' } 'introuvable.*pc-bureau'
}

Test-Case 'un tailnet vide est signale explicitement' {
    Assert-Throws { Resolve-TailscalePeer -Machines @() -Nom 'pc-bureau' } 'aucune autre machine'
}

# -------------------------------- 5. garde-fous des scripts operationnels --

Write-Host "`nGarde-fous des scripts operationnels" -ForegroundColor Cyan

# Les scripts destines a la machine de l utilisateur. Les tests eux-memes sont
# exclus : ils citent les motifs interdits pour pouvoir les chercher.
$operationnels = Get-ChildItem -Path (Join-Path $repo 'scripts') -Filter '*.ps1' -Recurse -File |
    Where-Object { $_.FullName -notmatch '[\\/]tests[\\/]' }

$sources = @{}
foreach ($f in $operationnels) {
    $sources[[IO.Path]::GetRelativePath($repo, $f.FullName).Replace('\', '/')] = (Get-Content -Raw -Path $f.FullName)
}

foreach ($rel in $sources.Keys | Sort-Object) {
    $texte = $sources[$rel]

    Test-Case "aucune commande destructrice : $rel" {
        # Limites de mots indispensables : une recherche naive sur "del" trouve
        # "-Model", et "rm" trouve "Format".
        $interdits = @(
            '\bRemove-Item\b'
            '\bRemove-ItemProperty\b'
            '\bRemove-NetFirewallRule\b'
            '\bClear-Disk\b'
            '\bFormat-Volume\b'
            '\bUninstall-\w+'
            # Alias de suppression employes comme commande, en debut d instruction.
            '(?m)^\s*(del|rm|rmdir|erase|ri)\s'
        )
        foreach ($motif in $interdits) {
            $m = [regex]::Match($texte, $motif)
            if ($m.Success) {
                throw "commande potentiellement destructrice ligne $(Get-LineNumber $texte $m.Index) : '$($m.Value.Trim())'"
            }
        }
    }
}

# Chaque script n a le droit d ecrire QUE les variables d environnement
# persistantes listees ici. Les affectations $env: ne durent que le temps de la
# session et ne sont donc pas concernees.
$variablesAutorisees = @{
    'scripts/install-ia-locale.ps1' = @('OLLAMA_CONTEXT_LENGTH')
    'scripts/connect-tailscale.ps1' = @('OLLAMA_HOST')
}

foreach ($rel in $sources.Keys | Sort-Object) {
    $texte = $sources[$rel]

    Test-Case "aucune configuration systeme inattendue : $rel" {
        $permises = @()
        if ($variablesAutorisees.ContainsKey($rel)) { $permises = $variablesAutorisees[$rel] }

        foreach ($m in [regex]::Matches($texte, "SetEnvironmentVariable\(\s*'([^']+)'")) {
            $nom = $m.Groups[1].Value
            if ($permises -notcontains $nom) {
                throw "ecriture de la variable '$nom' ligne $(Get-LineNumber $texte $m.Index), non prevue par le contrat du script"
            }
        }
    }
}

foreach ($rel in @('scripts/install-ia-locale.ps1', 'scripts/connect-tailscale.ps1')) {
    Test-Case "le mode simulation -DryRun existe : $rel" {
        if ($sources[$rel] -notmatch '\[switch\]\$DryRun') { throw 'parametre -DryRun absent' }
    }
}

# --- script d installation ---

$installateur = $sources['scripts/install-ia-locale.ps1']

Test-Case 'la verification GPU par "ollama ps" est presente' {
    if ($installateur -notmatch 'ollama ps') { throw '"ollama ps" absent : impossible de verifier le GPU' }
}

Test-Case 'le script reutilise Select-LocalModel au lieu de dupliquer la regle' {
    if ($installateur -notmatch 'Select-LocalModel') { throw 'logique VRAM dupliquee' }
}

# --- script de connexion Tailscale ---

$connexion = $sources['scripts/connect-tailscale.ps1']

Test-Case 'la liaison est prouvee par "tailscale ping"' {
    if ($connexion -notmatch 'tailscale ping|\$ts ping') {
        throw '"tailscale ping" absent : la connexion ne serait pas verifiee'
    }
}

Test-Case 'le script reutilise Resolve-TailscalePeer au lieu de dupliquer la regle' {
    if ($connexion -notmatch 'Resolve-TailscalePeer') { throw 'regle de designation dupliquee' }
    if ($connexion -match '(?m)^\s*function\s+Resolve-TailscalePeer') {
        throw 'la regle est redefinie dans le script au lieu d etre chargee depuis scripts/lib'
    }
}

Test-Case 'Ollama n est jamais publie sur toutes les interfaces' {
    # Se lier a toutes les interfaces exposerait le modele au reseau local et
    # au Wi-Fi public ; seule l adresse Tailscale de la machine doit servir.
    # Le commentaire du script cite l adresse a proscrire : on ne teste donc
    # que le code.
    if ((Get-CodeSansCommentaires $connexion) -match '0\.0\.0\.0') {
        throw 'le partage deborderait du tailnet : liaison a toutes les interfaces'
    }
}

Test-Case 'la cle d authentification n est ni affichee ni ecrite sur disque' {
    $suspects = @('Write-\w+', 'Out-File', 'Set-Content', 'Add-Content', 'Out-Host')
    foreach ($ligne in ($connexion -split "`n")) {
        if ($ligne -notmatch '\$AuthKey') { continue }
        foreach ($motif in $suspects) {
            if ($ligne -match $motif) { throw "la cle pourrait fuir : $($ligne.Trim())" }
        }
    }
}

# ----------------------------------------------------------------- resultat --

Write-Host ''
Write-Host "Resultat : $script:Passed reussis, $script:Failed echoues" -ForegroundColor $(
    if ($script:Failed -gt 0) { 'Red' } else { 'Green' })
Write-Host ''

exit $(if ($script:Failed -gt 0) { 1 } else { 0 })

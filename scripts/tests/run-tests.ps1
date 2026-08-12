#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Tests du depot : syntaxe de tous les scripts + logique de choix du modele.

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

# ------------------------------------------------ 2. logique de choix VRAM --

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

# ------------------------------------ 3. garde-fous sur le script principal --

Write-Host "`nGarde-fous du script d installation" -ForegroundColor Cyan

$installer = Join-Path $repo 'scripts/install-ia-locale.ps1'
$texte = Get-Content -Raw -Path $installer

Test-Case 'le mode simulation -DryRun existe' {
    if ($texte -notmatch '\[switch\]\$DryRun') { throw 'parametre -DryRun absent' }
}

Test-Case 'la verification GPU par « ollama ps » est presente' {
    if ($texte -notmatch 'ollama ps') { throw '« ollama ps » absent : impossible de verifier le GPU' }
}

Test-Case 'le script reutilise Select-LocalModel au lieu de dupliquer la regle' {
    if ($texte -notmatch 'Select-LocalModel') { throw 'logique VRAM dupliquee' }
}

Test-Case 'aucune commande destructrice' {
    # Limites de mots indispensables : une recherche naive sur « del » trouve
    # « -Model », et « rm » trouve « Format ».
    $interdits = @(
        '\bRemove-Item\b'
        '\bRemove-ItemProperty\b'
        '\bClear-Disk\b'
        '\bFormat-Volume\b'
        '\bUninstall-\w+'
        # Alias de suppression employes comme commande, en debut d instruction.
        '(?m)^\s*(del|rm|rmdir|erase|ri)\s'
    )
    foreach ($motif in $interdits) {
        $m = [regex]::Match($texte, $motif)
        if ($m.Success) {
            $ligne = ($texte.Substring(0, $m.Index) -split "`n").Count
            throw "commande potentiellement destructrice ligne $ligne : « $($m.Value.Trim()) »"
        }
    }
}

# --------------------------------- 4. garde-fous sur l indicateur MetaTrader --

Write-Host "`nGarde-fous du scanner SMC (MQL5)" -ForegroundColor Cyan

$mq5 = Get-Content -Raw -Path (Join-Path $repo 'mql5/SMC_SCAN_D1_ARME.mq5')

Test-Case 'aucun accent dans le .mq5' {
    # MetaEditor compile sous Windows avec un encodage qui n est pas UTF-8.
    $m = [regex]::Match($mq5, '[^\x00-\x7F]')
    if ($m.Success) {
        $ligne = ($mq5.Substring(0, $m.Index) -split "`n").Count
        throw "caractere non-ASCII ligne $ligne : « $($m.Value) »"
    }
}

Test-Case 'le veto anti-spike compare « DEX » comme un mot entier' {
    # « INDEX » contient « DEX », et tous les synthetiques Deriv finissent par
    # « Index ». Une recherche par sous-chaine classait donc toute la cote
    # comme instruments a spikes, et captait les « Skew Step ... Up » avant
    # leur propre regle - ce qui INVERSAIT leur sens de spike. Un veto
    # inverse autorise precisement le trade que la regle interdit.
    if ($mq5 -match 'StringFind\(\s*u\s*,\s*"DEX"') {
        throw 'recherche par sous-chaine sur DEX : « INDEX » la declenche'
    }
    if ($mq5 -notmatch '==\s*"DEX"') {
        throw 'comparaison par mot entier sur DEX absente'
    }
}

Test-Case 'lecture seule : aucun envoi d ordre' {
    $interdits = @(
        '\bOrderSend\b', '\bOrderSendAsync\b', '\bCTrade\b',
        '\bPositionOpen\b', '\bPositionClose\b',
        '\bOrderClose\b', '\bOrderModify\b', '\bOrderDelete\b'
    )
    foreach ($motif in $interdits) {
        $m = [regex]::Match($mq5, $motif)
        if ($m.Success) {
            $ligne = ($mq5.Substring(0, $m.Index) -split "`n").Count
            throw "envoi d ordre ligne $ligne : « $($m.Value) »"
        }
    }
}

Test-Case 'le filtre sait isoler un etat SEUL, pas seulement un seuil' {
    if ($mq5 -match 'InpShowOnlyHot') { throw 'ancien booleen toujours present' }
    foreach ($m in 'AFF_PRET_SEUL', 'AFF_ARME_SEUL', 'AFF_DECLENCHE', 'AFF_DANS_SEUL') {
        if ($mq5 -notmatch $m) { throw "mode $m absent" }
    }
    # Un seuil ne peut pas exprimer « cet etat et lui seul » : il faut une
    # egalite. PRET seul et PRET-et-mieux repondent a deux usages differents.
    if ($mq5 -notmatch 'st\s*==\s*ST_READY') { throw 'PRET seul non exprimable' }
    if ($mq5 -notmatch '!EtatAffiche\(') { throw 'filtre non applique au tableau' }
    # Un tableau vide doit dire POURQUOI il est vide, sinon l outil a l air casse.
    if ($mq5 -notmatch 'masques par le filtre') {
        throw 'un tableau vide par filtrage n annonce pas ce qu il masque'
    }
}

Test-Case 'les valeurs de l enum de filtrage restent stables' {
    # Renumeroter AFF_DECLENCHE aurait bascule en silence un reglage deja
    # enregistre vers un autre mode.
    if ($mq5 -notmatch 'AFF_DECLENCHE\s*=\s*3') { throw 'AFF_DECLENCHE a change de valeur' }
    if ($mq5 -notmatch 'AFF_PRET_PLUS\s*=\s*1') { throw 'AFF_PRET_PLUS a change de valeur' }
    if ($mq5 -notmatch 'AFF_ARME_PLUS\s*=\s*2') { throw 'AFF_ARME_PLUS a change de valeur' }
}

Test-Case 'le score d un POI n est pas une constante' {
    # Tout FVG valait 1.00 d office, sans etre regarde : 227 des 309 POI
    # retenus sur un scan reel etaient des FVG, dont 74 trop minces pour
    # porter un stop.
    # Le plafonnement « si score > 1 alors 1 » est legitime : on cible le
    # motif reellement supprime, l affectation seche suivie de la validation.
    if ($mq5 -match 'score\s*=\s*1\.0\s*;\s*\w+\.valid') {
        throw 'score constant encore attribue a la construction'
    }
    # 1 definition + 7 sites de construction (2 OB, 2 Breaker, 2 FVG, 1 SCOB)
    $n = ([regex]::Matches($mq5, 'ScoreZone\s*\(')).Count
    if ($n -lt 8) { throw "bareme unique pas applique partout : $n occurrences sur 8" }
}

Test-Case 'le seuil d epaisseur se deduit du placement du stop' {
    # Il n est pas choisi : l entree etant au milieu de la zone,
    # risque = epaisseur/2 + tampon. Le risque ne depasse donc le plancher
    # qu a partir de 2 x (InpSLMinATR - InpSLBufferATR).
    if ($mq5 -notmatch '2\.0\s*\*\s*\(\s*InpSLMinATR\s*-\s*InpSLBufferATR\s*\)') {
        throw 'seuil d epaisseur code en dur au lieu d etre deduit'
    }
}

Test-Case 'le choix du POI arbitre qualite et distance' {
    # L ancienne selection prenait la plus proche sans regarder le score.
    if ($mq5 -notmatch 'rank\s*=\s*zones\[k\]\.score\s*/') {
        throw 'selection par score / distance absente'
    }
}

Test-Case 'la valeur du point n est pas ecrasee par la taille de contrat' {
    # SYMBOL_TRADE_TICK_VALUE est deja exprime dans la devise du compte :
    # tv/ts est donc juste, conversion comprise. Le repli sur
    # SYMBOL_TRADE_CONTRACT_SIZE cassait les paires cotees loin du dollar -
    # EURJPY annoncait 41.95 % de risque la ou il y en avait 0.81 %.
    if ($mq5 -match 'valUnit\s*=\s*ct\b') {
        throw 'repli sur la taille de contrat toujours present'
    }
    if ($mq5 -notmatch 'valUnit\s*=\s*\(ts\s*>\s*0\.0\)\s*\?\s*tv\s*/\s*ts') {
        throw 'la valeur du point ne vient plus de tick_value / tick_size'
    }
}

Test-Case 'le compteur d essais est remis a zero apres synchronisation' {
    # Sans cette remise a zero, un symbole ayant depasse le plafond reste
    # NODATA pour toujours, meme une fois son historique arrive.
    $n = ([regex]::Matches($mq5, '\.tries\s*=\s*0\s*;')).Count
    if ($n -lt 2) {
        throw "remise a zero absente : $n occurrence(s), initialisation + reset attendus"
    }
}

Test-Case 'les alertes passent par une file' {
    # L etranglement global perdait definitivement les transitions simultanees :
    # prevState etant deja mis a jour, elles ne se reproduisaient jamais.
    if ($mq5 -notmatch 'FlushAlerts\s*\(') { throw 'file d alertes absente' }
    if ($mq5 -match 'g_lastAlert') { throw 'ancien etranglement toujours present' }
}

Test-Case 'les seuils d historique sont regles par timeframe' {
    # Un plancher unique de 60 bougies excluait definitivement tout instrument
    # de moins de ~14 mois : 336 symboles sur 600 sur un scan reel.
    foreach ($p in 'InpMinBarsD1', 'InpMinBarsW1', 'InpMinBarsH4', 'InpMinBarsH1') {
        if ($mq5 -notmatch "input\s+int\s+$p") { throw "$p absent" }
    }
}

# ----------------------------------------------------------------- resultat --

Write-Host ''
Write-Host "Resultat : $script:Passed reussis, $script:Failed echoues" -ForegroundColor $(
    if ($script:Failed -gt 0) { 'Red' } else { 'Green' })
Write-Host ''

exit $(if ($script:Failed -gt 0) { 1 } else { 0 })

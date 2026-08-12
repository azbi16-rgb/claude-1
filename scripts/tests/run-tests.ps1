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

# ------------------------------------------- 4. pas d accent dans les .ps1 --

# Les scripts sont executes par powershell.exe 5.1 sous Windows, dont
# l encodage par defaut n est pas UTF-8 : un accent y devient illisible.
# La plage testee couvre les lettres latines accentuees sans toucher aux
# guillemets « » (U+00AB / U+00BB), eux inoffensifs.

Write-Host "`nEncodage des scripts PowerShell" -ForegroundColor Cyan

# Motif ecrit en echappements Unicode : sinon ce fichier se signalerait
# lui-meme, puisqu il fait partie des scripts analyses.
$accentue = [regex]::new('[' + [char]0x00C0 + '-' + [char]0x00FF + ']')

foreach ($f in $scripts) {
    $rel = [IO.Path]::GetRelativePath($repo, $f.FullName)
    Test-Case "sans accent : $rel" {
        $contenu = Get-Content -Raw -Path $f.FullName
        $m = $accentue.Match($contenu)
        if ($m.Success) {
            $ligne = ($contenu.Substring(0, $m.Index) -split "`n").Count
            throw "caractere accentue ligne $ligne : U+$('{0:X4}' -f [int][char]$m.Value)"
        }
    }
}

# --------------------------------------------------- 5. URL du serveur FMP --

Write-Host "`nConstruction de l URL du serveur MCP FMP" -ForegroundColor Cyan

. (Join-Path $repo 'scripts/lib/Get-FmpMcpUrl.ps1')

Test-Case 'l adresse officielle est bien celle documentee par FMP' {
    Assert-Equal 'https://financialmodelingprep.com/mcp' (Get-FmpMcpEndpoint)
}

Test-Case 'la cle est placee dans la chaine de requete' {
    # FMP refuse la cle en en-tete : elle DOIT etre dans l URL.
    Assert-Equal 'https://financialmodelingprep.com/mcp?apikey=abc123' (Get-FmpMcpUrl -ApiKey 'abc123')
}

Test-Case 'une cle contenant un caractere special est encodee' {
    $u = Get-FmpMcpUrl -ApiKey 'a+b/c=d&e'
    $valeur = ($u -split 'apikey=', 2)[1]
    if ($valeur -match '[+/=&]') { throw "caractere non encode dans <$valeur>" }
    Assert-Equal 'https://financialmodelingprep.com/mcp?apikey=a%2Bb%2Fc%3Dd%26e' $u
}

Test-Case 'les espaces autour de la cle sont ignores' {
    Assert-Equal (Get-FmpMcpUrl -ApiKey 'abc123') (Get-FmpMcpUrl -ApiKey "  abc123`t")
}

Test-Case 'le mode masque ne laisse pas fuiter la cle' {
    $u = Get-FmpMcpUrl -ApiKey 'cle_tres_secrete_9999' -Masked
    if ($u -match 'secrete') { throw "la cle apparait dans <$u>" }
    if ($u -notmatch '9999$') { throw "les 4 derniers caracteres devraient rester lisibles : <$u>" }
}

Test-Case 'une cle vide est refusee' {
    try {
        Get-FmpMcpUrl -ApiKey '   ' | Out-Null
        throw 'aucune erreur levee alors que la cle est vide'
    }
    catch {
        if ($_.Exception.Message -notmatch 'vide') { throw $_ }
    }
}

# --------------------------- 6. garde-fous sur le script de configuration --

Write-Host "`nGarde-fous du script de configuration MCP" -ForegroundColor Cyan

$configurateur = Join-Path $repo 'scripts/configure-mcp-fmp.ps1'
$texteMcp = Get-Content -Raw -Path $configurateur

Test-Case 'le mode simulation -DryRun existe' {
    if ($texteMcp -notmatch '\[switch\]\$DryRun') { throw 'parametre -DryRun absent' }
}

Test-Case 'le script reutilise Get-FmpMcpUrl au lieu de coder l URL en dur' {
    if ($texteMcp -notmatch 'Get-FmpMcpUrl') { throw 'URL potentiellement dupliquee' }
    if ($texteMcp -match 'financialmodelingprep\.com/mcp') {
        throw 'adresse du serveur ecrite en dur : elle vit dans scripts/lib/Get-FmpMcpUrl.ps1'
    }
}

Test-Case 'la cle est verifiee par un appel reel, pas seulement par tools/list' {
    # tools/list repond meme avec une cle invalide : seul tools/call tranche.
    if ($texteMcp -notmatch 'tools/call') { throw 'aucun appel reel : la cle ne serait pas verifiee' }
}

Test-Case 'aucune cle API n est ecrite en dur' {
    if ($texteMcp -match '(?i)apikey\s*=\s*[''"][A-Za-z0-9]{8,}') { throw 'cle API en dur dans le script' }
}

Test-Case 'aucune commande destructrice' {
    $interdits = @(
        '\bRemove-Item\b'
        '\bRemove-ItemProperty\b'
        '\bUninstall-\w+'
        # « claude mcp remove » reellement invoque : le script se contente de
        # citer la commande dans un message, jamais de l executer.
        '(?m)^\s*&?\s*claude\s+mcp\s+remove\b'
        '(?m)^\s*(del|rm|rmdir|erase|ri)\s'
    )
    foreach ($motif in $interdits) {
        $m = [regex]::Match($texteMcp, $motif)
        if ($m.Success) {
            $ligne = ($texteMcp.Substring(0, $m.Index) -split "`n").Count
            throw "commande potentiellement destructrice ligne $ligne : « $($m.Value.Trim()) »"
        }
    }
}

# ------------------------------------------------- 7. coherence de .mcp.json --

Write-Host "`nDeclaration .mcp.json du depot" -ForegroundColor Cyan

$mcpJson = Join-Path $repo '.mcp.json'
$texteJson = Get-Content -Raw -Path $mcpJson

Test-Case '.mcp.json est un JSON valide declarant un serveur en HTTP' {
    $conf = $texteJson | ConvertFrom-Json
    if (-not $conf.mcpServers.fmp) { throw 'serveur « fmp » absent' }
    Assert-Equal 'http' $conf.mcpServers.fmp.type
}

Test-Case '.mcp.json pointe sur la meme adresse que Get-FmpMcpEndpoint' {
    $conf = $texteJson | ConvertFrom-Json
    $attendu = '{0}?apikey=${{FMP_API_KEY}}' -f (Get-FmpMcpEndpoint)
    Assert-Equal $attendu $conf.mcpServers.fmp.url
}

Test-Case '.mcp.json ne contient aucune cle en clair' {
    # Le fichier est versionne : il ne doit porter que la substitution.
    if ($texteJson -notmatch '\$\{FMP_API_KEY\}') { throw 'la substitution ${FMP_API_KEY} a disparu' }
    if ($texteJson -match 'apikey=(?!\$\{FMP_API_KEY\})[A-Za-z0-9]') { throw 'cle API en clair dans un fichier versionne' }
}

# ----------------------------------------------------------------- resultat --

Write-Host ''
Write-Host "Resultat : $script:Passed reussis, $script:Failed echoues" -ForegroundColor $(
    if ($script:Failed -gt 0) { 'Red' } else { 'Green' })
Write-Host ''

exit $(if ($script:Failed -gt 0) { 1 } else { 0 })

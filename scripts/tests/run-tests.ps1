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

# ----------------------------------------- 4. garde-fous du client Deriv --

Write-Host "`nGarde-fous du client API Deriv" -ForegroundColor Cyan

$deriv = Join-Path $repo 'scripts/deriv/Connect-DerivApi.ps1'
$derivTexte = Get-Content -Raw -Path $deriv

Test-Case 'le jeton est lu dans l environnement, jamais code en dur' {
    if ($derivTexte -notmatch '\$env:DERIV_API_TOKEN') {
        throw 'le script ne lit pas DERIV_API_TOKEN'
    }
}

Test-Case 'aucun jeton reel ne traine dans le depot' {
    # Motif assemble a l execution : le litteral complet ne doit apparaitre
    # nulle part, pas meme dans ce fichier de test.
    $motif = 'pat' + '_[0-9a-fA-F]{24,}'
    $fichiers = Get-ChildItem -Path $repo -Include '*.ps1', '*.md', '*.json' -Recurse -File |
        Where-Object { $_.FullName -notmatch 'node_modules' }
    foreach ($f in $fichiers) {
        $contenu = Get-Content -Raw -Path $f.FullName
        if ($contenu -match $motif) {
            $rel = [IO.Path]::GetRelativePath($repo, $f.FullName)
            throw "jeton API expose dans $rel"
        }
    }
}

Test-Case 'le client Deriv reste en lecture seule' {
    # L API passe les ordres par les cles buy / sell / proposal : leur absence
    # garantit qu aucune execution n est possible depuis ce script.
    $interdits = @('\bbuy\b', '\bsell\b', '\bproposal\b', '\bcopy_start\b', '\bcashier\b')
    foreach ($motif in $interdits) {
        $m = [regex]::Match($derivTexte, $motif)
        if ($m.Success) {
            $ligne = ($derivTexte.Substring(0, $m.Index) -split "`n").Count
            throw "operation d ecriture ligne $ligne : « $($m.Value) »"
        }
    }
}

# ------------------------------- 5. session Deriv complete contre un faux --

Write-Host "`nSession Deriv de bout en bout (faux serveur local)" -ForegroundColor Cyan

# Un port libre choisi par le systeme : deux executions simultanees ne se
# marchent pas dessus.
$sonde = New-Object System.Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
$sonde.Start()
$port = $sonde.LocalEndpoint.Port
$sonde.Stop()

$mock = Join-Path $repo 'scripts/tests/Start-MockDerivApi.ps1'
$job = Start-Job -FilePath $mock -ArgumentList $port, 4, 'jeton-de-test'

function Wait-MockReady {
    param([int]$Port, [int]$TimeoutSec = 20)
    $limite = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $limite) {
        $client = New-Object System.Net.Sockets.TcpClient
        try {
            $client.Connect('127.0.0.1', $Port)
            return $true
        }
        catch { Start-Sleep -Milliseconds 250 }
        finally { $client.Dispose() }
    }
    return $false
}

try {
    if (-not (Wait-MockReady -Port $port)) {
        throw "le faux serveur n a pas demarre sur le port $port"
    }
    $endpoint = "ws://127.0.0.1:$port"

    Test-Case 'une session valide affiche compte, marche et cotations' {
        $sortie = & $deriv -Endpoint $endpoint -Token 'jeton-de-test' `
            -Symbol 'R_75' -TimeoutSec 15 *>&1 | Out-String

        foreach ($attendu in @(
                'canal WebSocket ouvert'
                'VRTC1234567'
                'demo'
                'Volatility 75 Index'
                'Connexion operationnelle')) {
            if ($sortie -notmatch [regex]::Escape($attendu)) {
                throw "« $attendu » absent de la sortie :`n$sortie"
            }
        }
    }

    Test-Case 'un jeton refuse remonte l erreur de l API' {
        try {
            & $deriv -Endpoint $endpoint -Token 'mauvais-jeton' -TimeoutSec 15 *>&1 | Out-Null
            throw 'aucune erreur levee alors que le jeton est invalide'
        }
        catch {
            if ($_.Exception.Message -notmatch 'InvalidToken') {
                throw "erreur inattendue : $($_.Exception.Message)"
            }
        }
    }

    Test-Case 'un symbole inconnu est signale avant toute cotation' {
        try {
            & $deriv -Endpoint $endpoint -Token 'jeton-de-test' `
                -Symbol 'SYMBOLE_BIDON' -TimeoutSec 15 *>&1 | Out-Null
            throw 'aucune erreur levee alors que le symbole est inconnu'
        }
        catch {
            if ($_.Exception.Message -notmatch 'inconnu') {
                throw "erreur inattendue : $($_.Exception.Message)"
            }
        }
    }

    Test-Case 'sans jeton, le script explique comment en fournir un' {
        try {
            & $deriv -Endpoint $endpoint -Token '' -TimeoutSec 15 *>&1 | Out-Null
            throw 'aucune erreur levee alors que le jeton est absent'
        }
        catch {
            if ($_.Exception.Message -notmatch 'DERIV_API_TOKEN') {
                throw "message d aide absent : $($_.Exception.Message)"
            }
        }
    }
}
finally {
    Stop-Job $job -ErrorAction SilentlyContinue
    Remove-Job $job -Force -ErrorAction SilentlyContinue
}

# ----------------------------------------------------------------- resultat --

Write-Host ''
Write-Host "Resultat : $script:Passed reussis, $script:Failed echoues" -ForegroundColor $(
    if ($script:Failed -gt 0) { 'Red' } else { 'Green' })
Write-Host ''

exit $(if ($script:Failed -gt 0) { 1 } else { 0 })

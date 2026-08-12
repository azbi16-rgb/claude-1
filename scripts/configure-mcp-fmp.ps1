#Requires -Version 5.1
<#
.SYNOPSIS
    Branche le serveur MCP de Financial Modeling Prep (FMP) sur Claude.

.DESCRIPTION
    FMP publie un serveur MCP distant officiel : 28 outils, ~250 points de
    donnees (cotations, etats financiers, calendriers, forex, crypto,
    matieres premieres). Il n'y a rien a installer, seulement une URL a
    declarer aupres du client.

    Ce script :
      1. recupere la cle API (parametre, variable d'environnement, ou saisie) ;
      2. VERIFIE la cle en interrogeant reellement le serveur MCP ;
      3. enregistre la cle dans la variable utilisateur FMP_API_KEY ;
      4. declare le serveur aupres de Claude Code ;
      5. rappelle la marche a suivre pour Claude Desktop et claude.ai ;
      6. verifie que la declaration est bien prise en compte.

    Le script ne supprime rien : ni fichier, ni serveur MCP deja declare, ni
    variable d'environnement autre que FMP_API_KEY. Si un serveur du meme nom
    existe deja, il le signale et s'arrete plutot que de l'ecraser.

.PARAMETER ApiKey
    Cle API FMP. A defaut : $env:FMP_API_KEY, puis la variable utilisateur,
    puis une saisie masquee.

.PARAMETER ServerName
    Nom du serveur MCP cote client. Par defaut « fmp ».

.PARAMETER Scope
    Portee de la declaration Claude Code : user (defaut), local ou project.

.PARAMETER DryRun
    Verifie la cle mais n'ecrit rien : ni variable, ni configuration.

.PARAMETER VerifyOnly
    S'arrete apres la verification de la cle. Utile pour diagnostiquer.

.PARAMETER SkipClaudeCode
    Ne declare pas le serveur aupres de Claude Code.

.PARAMETER CopyUrl
    Copie l'URL de connexion (cle comprise) dans le presse-papiers, pour la
    coller dans « Connecteur personnalise » de Claude Desktop ou claude.ai.

.EXAMPLE
    .\configure-mcp-fmp.ps1 -DryRun
    .\configure-mcp-fmp.ps1 -ApiKey "ma_cle_fmp"
    .\configure-mcp-fmp.ps1 -VerifyOnly
    .\configure-mcp-fmp.ps1 -CopyUrl -SkipClaudeCode
#>

[CmdletBinding()]
param(
    [string]$ApiKey,
    [string]$ServerName = 'fmp',
    [ValidateSet('user', 'local', 'project')]
    [string]$Scope = 'user',
    [switch]$DryRun,
    [switch]$VerifyOnly,
    [switch]$SkipClaudeCode,
    [switch]$CopyUrl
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

# L'URL vit dans scripts/lib pour n'exister qu'a un seul endroit.
. (Join-Path $PSScriptRoot 'lib/Get-FmpMcpUrl.ps1')

# --------------------------------------------------------- client MCP minimal --

function Invoke-FmpMcp {
    <#
    .SYNOPSIS
        Envoie une requete JSON-RPC au serveur MCP FMP (transport HTTP).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Method,
        [hashtable]$Params,
        [string]$SessionId,
        [switch]$Notification
    )

    $corps = @{ jsonrpc = '2.0'; method = $Method }
    if (-not $Notification) { $corps['id'] = 1 }
    if ($Params) { $corps['params'] = $Params }

    $entetes = @{ 'Accept' = 'application/json, text/event-stream' }
    if ($SessionId) { $entetes['Mcp-Session-Id'] = $SessionId }

    $reponse = Invoke-WebRequest -Uri $Url -Method Post -UseBasicParsing `
        -ContentType 'application/json' -Headers $entetes `
        -Body ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $corps -Depth 8)))

    # L'en-tete de session n'est renvoye qu'a l'initialisation. Selon la
    # version de PowerShell il arrive en chaine ou en tableau de chaines.
    $session = $null
    if ($reponse.Headers -and $reponse.Headers['Mcp-Session-Id']) {
        $brut = $reponse.Headers['Mcp-Session-Id']
        $session = if ($brut -is [array]) { $brut[0] } else { $brut }
    }

    $texte = $reponse.Content
    if ($texte -is [array]) { $texte = ($texte -join '') }

    # Le serveur peut repondre en JSON simple ou en flux SSE.
    if ($texte -match '(?m)^data:\s*(.+)$') { $texte = $Matches[1] }

    $charge = if ([string]::IsNullOrWhiteSpace($texte)) { $null } else { $texte | ConvertFrom-Json }

    [pscustomobject]@{
        SessionId = $session
        Payload   = $charge
    }
}

function Test-FmpApiKey {
    <#
    .SYNOPSIS
        Prouve que la cle fonctionne : poignee de main, liste des outils, puis
        un appel reel. Seul l'appel reel valide la cle -- le serveur laisse
        passer « tools/list » meme avec une cle invalide.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ApiKey)

    $url = Get-FmpMcpUrl -ApiKey $ApiKey

    $init = Invoke-FmpMcp -Url $url -Method 'initialize' -Params @{
        protocolVersion = '2025-06-18'
        capabilities    = @{}
        clientInfo      = @{ name = 'configure-mcp-fmp'; version = '1.0' }
    }

    if ($init.Payload.error) {
        throw "poignee de main refusee : $($init.Payload.error.message)"
    }
    $session = $init.SessionId
    $serveur = $init.Payload.result.serverInfo.name

    $null = Invoke-FmpMcp -Url $url -Method 'notifications/initialized' -SessionId $session -Notification

    $liste = Invoke-FmpMcp -Url $url -Method 'tools/list' -SessionId $session
    if ($liste.Payload.error) { throw "tools/list a echoue : $($liste.Payload.error.message)" }
    $outils = @($liste.Payload.result.tools)

    # Appel reel : c'est lui qui distingue une cle valide d'une cle refusee.
    $appel = Invoke-FmpMcp -Url $url -Method 'tools/call' -SessionId $session -Params @{
        name      = 'quote'
        arguments = @{ endpoint = 'quote'; symbol = 'AAPL' }
    }
    if ($appel.Payload.error) { throw "tools/call a echoue : $($appel.Payload.error.message)" }

    $contenu = ($appel.Payload.result.content | ForEach-Object { $_.text }) -join ' '
    if ($appel.Payload.result.isError) {
        if ($contenu -match 'Invalid API KEY|Authentication failed') {
            throw 'cle API refusee par FMP. Verifiez-la sur le tableau de bord FMP.'
        }
        throw "appel de test en erreur : $contenu"
    }

    [pscustomobject]@{
        Server    = $serveur
        ToolCount = $outils.Count
        Tools     = ($outils | ForEach-Object { $_.name })
        Sample    = $contenu.Substring(0, [Math]::Min(160, $contenu.Length))
    }
}

# ------------------------------------------------------------------ etape 1 --

Write-Step 'Etape 1/6 : recuperation de la cle API FMP'

if ($DryRun) { Write-Warn 'Mode simulation : la cle est verifiee, mais rien ne sera enregistre.' }

$source = 'parametre -ApiKey'
if (-not $ApiKey) {
    if ($env:FMP_API_KEY) {
        $ApiKey = $env:FMP_API_KEY
        $source = 'variable d environnement FMP_API_KEY'
    }
}
if (-not $ApiKey) {
    $utilisateur = [Environment]::GetEnvironmentVariable('FMP_API_KEY', 'User')
    if ($utilisateur) {
        $ApiKey = $utilisateur
        $source = 'variable utilisateur FMP_API_KEY'
    }
}
if (-not $ApiKey) {
    Write-Note 'Cle introuvable. Creez-en une (offre gratuite comprise) sur :'
    Write-Note '  https://site.financialmodelingprep.com/developer/docs/dashboard'
    $secret = Read-Host -Prompt '  Cle API FMP' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    try { $ApiKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    $source = 'saisie interactive'
}

if ([string]::IsNullOrWhiteSpace($ApiKey)) { Stop-Script 'aucune cle API fournie.' }
$ApiKey = $ApiKey.Trim()

Write-Ok "Cle obtenue ($source)"
Write-Note "URL de connexion : $(Get-FmpMcpUrl -ApiKey $ApiKey -Masked)"

# ------------------------------------------------------------------ etape 2 --

Write-Step 'Etape 2/6 : verification de la cle contre le serveur MCP'

try {
    # PowerShell 5.1 negocie encore TLS 1.0 par defaut sur certaines machines.
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}
catch {
    Write-Note 'Protocole TLS laisse au reglage par defaut du systeme.'
}

try {
    $diagnostic = Test-FmpApiKey -ApiKey $ApiKey
}
catch {
    Stop-Script "verification impossible : $($_.Exception.Message)"
}

Write-Ok "Serveur joint : $($diagnostic.Server)"
Write-Ok "$($diagnostic.ToolCount) outils exposes"
Write-Ok 'Appel de test « quote AAPL » : reponse recue, la cle est valide'
Write-Note "Extrait : $($diagnostic.Sample)"

if ($VerifyOnly) {
    Write-Host "`n  Verification terminee. Rien n'a ete modifie.`n" -ForegroundColor Green
    exit 0
}

# ------------------------------------------------------------------ etape 3 --

Write-Step 'Etape 3/6 : enregistrement de la variable FMP_API_KEY'

$deja = [Environment]::GetEnvironmentVariable('FMP_API_KEY', 'User')
if ($deja -and $deja -ne $ApiKey) {
    Write-Warn 'Une valeur differente existe deja : elle va etre remplacee par la cle verifiee.'
}

if ($DryRun) {
    Write-Note '(simulation) FMP_API_KEY serait enregistree pour l utilisateur courant.'
}
else {
    [Environment]::SetEnvironmentVariable('FMP_API_KEY', $ApiKey, 'User')
    $env:FMP_API_KEY = $ApiKey
    Write-Ok 'FMP_API_KEY enregistree (portee utilisateur)'
    Write-Note 'Les consoles deja ouvertes ne la verront qu apres redemarrage.'
}

Write-Note 'Le fichier .mcp.json du depot lit cette variable : la cle ne figure dans aucun fichier suivi par Git.'

# ------------------------------------------------------------------ etape 4 --

Write-Step 'Etape 4/6 : declaration aupres de Claude Code'

if ($SkipClaudeCode) {
    Write-Note 'Ignore a la demande (-SkipClaudeCode).'
}
else {
    $cli = Get-Command claude -ErrorAction SilentlyContinue
    if (-not $cli) {
        Write-Warn 'La commande « claude » est introuvable : Claude Code n est pas installe sur cette machine.'
        Write-Note 'Installation : npm install -g @anthropic-ai/claude-code'
    }
    else {
        $existe = $false
        try {
            $null = & claude mcp get $ServerName 2>&1
            $existe = ($LASTEXITCODE -eq 0)
        }
        catch {
            $existe = $false
        }

        if ($existe) {
            Write-Warn "Un serveur MCP nomme « $ServerName » est deja declare : il n est pas touche."
            Write-Note "Pour le remplacer, retirez-le vous-meme : claude mcp remove $ServerName"
        }
        elseif ($DryRun) {
            Write-Note "(simulation) claude mcp add -s $Scope -t http $ServerName <URL avec cle>"
        }
        else {
            $url = Get-FmpMcpUrl -ApiKey $ApiKey
            & claude mcp add -s $Scope -t http $ServerName $url
            if ($LASTEXITCODE -ne 0) { Stop-Script 'la declaration aupres de Claude Code a echoue.' }
            Write-Ok "Serveur « $ServerName » declare (portee $Scope)"
        }
    }
}

# ------------------------------------------------------------------ etape 5 --

Write-Step 'Etape 5/6 : Claude Desktop et claude.ai'

Write-Note 'Ces deux clients se configurent depuis l interface, pas depuis un fichier :'
Write-Note '  Reglages > Connecteurs > Ajouter un connecteur personnalise'
Write-Note '  Nom : FMP     URL : celle affichee a l etape 1, cle comprise'

if ($CopyUrl) {
    if (Get-Command Set-Clipboard -ErrorAction SilentlyContinue) {
        Get-FmpMcpUrl -ApiKey $ApiKey | Set-Clipboard
        Write-Ok 'URL complete copiee dans le presse-papiers (elle contient la cle : ne la collez nulle part ailleurs).'
    }
    else {
        Write-Warn 'Set-Clipboard indisponible sur cette machine.'
    }
}
else {
    Write-Note 'Ajoutez -CopyUrl pour copier l URL complete dans le presse-papiers.'
}

# ------------------------------------------------------------------ etape 6 --

Write-Step 'Etape 6/6 : verification finale'

if ($DryRun) {
    Write-Note '(simulation) aucune declaration a verifier.'
}
elseif ($SkipClaudeCode -or -not (Get-Command claude -ErrorAction SilentlyContinue)) {
    Write-Note 'Claude Code non configure ici : verifiez depuis le client que les outils FMP apparaissent.'
}
else {
    & claude mcp list
    Write-Note "Le serveur « $ServerName » doit apparaitre ci-dessus avec l etat « connected »."
}

Write-Host "`n  Termine. Demandez par exemple : « Compare le PER d Apple et de Microsoft sur 5 ans. »`n" -ForegroundColor Green

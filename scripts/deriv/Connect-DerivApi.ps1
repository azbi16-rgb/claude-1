#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Ouvre une session sur l API Deriv (WebSocket) et verifie que le jeton
    fonctionne : compte, devise, solde, portee du jeton, dernieres cotations.

.DESCRIPTION
    Client minimal, en LECTURE SEULE : le script interroge le compte et le
    marche, il ne passe jamais d ordre et ne modifie rien.

    Le jeton n est jamais ecrit dans un fichier ni affiche. Il est lu par
    defaut dans la variable d environnement DERIV_API_TOKEN, ce qui evite de le
    laisser dans l historique du terminal.

    Repose uniquement sur System.Net.WebSockets.ClientWebSocket, present des
    PowerShell 5.1 sous Windows : aucun module a installer.

.PARAMETER Token
    Jeton API Deriv. Par defaut $env:DERIV_API_TOKEN.

.PARAMETER AppId
    Identifiant d application Deriv. 1089 est l app_id public de demonstration,
    suffisant pour un usage personnel. Par defaut $env:DERIV_APP_ID sinon 1089.

.PARAMETER Symbol
    Symbole interroge pour la verification des cotations. Par defaut R_75
    (Volatility 75 Index, ouvert 24/7).

.PARAMETER TimeoutSec
    Delai maximal, en secondes, de chaque operation reseau.

.PARAMETER NoTick
    N interroge ni la liste des symboles ni les cotations : verifie seulement
    que le jeton est valide.

.PARAMETER Endpoint
    Point de terminaison WebSocket. N a de raison d etre change que pour les
    tests, qui pointent le script vers un faux serveur local.

.EXAMPLE
    $env:DERIV_API_TOKEN = 'votre-jeton'
    .\scripts\deriv\Connect-DerivApi.ps1

.EXAMPLE
    .\scripts\deriv\Connect-DerivApi.ps1 -Symbol R_100 -TimeoutSec 30

.NOTES
    Documentation de l API : https://developers.deriv.com/
#>

[CmdletBinding()]
param(
    [string]$Token = $env:DERIV_API_TOKEN,
    [string]$AppId = $(if ($env:DERIV_APP_ID) { $env:DERIV_APP_ID } else { '1089' }),
    [string]$Symbol = 'R_75',
    [ValidateRange(5, 120)]
    [int]$TimeoutSec = 20,
    [switch]$NoTick,
    [ValidatePattern('^wss?://')]
    [string]$Endpoint = 'wss://ws.derivws.com/websockets/v3'
)

$ErrorActionPreference = 'Stop'

# TLS 1.2 : PowerShell 5.1 ne l active pas toujours par defaut, et le point de
# terminaison Deriv le refuse en dessous.
try {
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}
catch {
    Write-Verbose "Impossible d ajuster SecurityProtocol : $($_.Exception.Message)"
}

# ------------------------------------------------------------- primitives --

function New-DerivCancellation {
    param([int]$Seconds)
    New-Object System.Threading.CancellationTokenSource ([TimeSpan]::FromSeconds($Seconds))
}

function Connect-DerivSocket {
    param([string]$Uri, [int]$TimeoutSec)

    $socket = New-Object System.Net.WebSockets.ClientWebSocket
    $cts = New-DerivCancellation -Seconds $TimeoutSec
    try {
        # « $null = » est indispensable : GetResult() sur une tache sans
        # resultat emet un VoidTaskResult qui polluerait la valeur de retour.
        $null = $socket.ConnectAsync([Uri]$Uri, $cts.Token).GetAwaiter().GetResult()
    }
    catch {
        # Derriere un proxy d entreprise ou dans un conteneur cloud, .NET route
        # deja la connexion par HTTPS_PROXY. Un echec vient alors presque
        # toujours d un refus de politique, pas d une panne : le dire evite de
        # chercher la cause du mauvais cote.
        $indice = ''
        $proxy = if ($env:HTTPS_PROXY) { $env:HTTPS_PROXY } else { $env:https_proxy }
        $hote = ([Uri]$Uri).Host
        if ($proxy -and -not ([Uri]$Uri).IsLoopback) {
            $indice = "`n  Le trafic passe par le proxy $proxy." +
                "`n  Si celui-ci refuse la destination, autorisez « $hote » dans la" +
                "`n  politique reseau (Claude Code : acces reseau « Custom »)."
        }
        throw "connexion impossible a $Uri : $($_.Exception.Message)$indice"
    }
    return $socket
}

function Send-DerivRequest {
    param($Socket, [hashtable]$Payload, [int]$TimeoutSec)

    $json = $Payload | ConvertTo-Json -Compress -Depth 6
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $segment = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $bytes)
    $cts = New-DerivCancellation -Seconds $TimeoutSec

    $null = $Socket.SendAsync(
        $segment,
        [System.Net.WebSockets.WebSocketMessageType]::Text,
        $true,
        $cts.Token).GetAwaiter().GetResult()
}

function Receive-DerivMessage {
    param($Socket, [int]$TimeoutSec)

    $buffer = New-Object byte[] 8192
    $segment = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $buffer)
    $builder = New-Object Text.StringBuilder
    $cts = New-DerivCancellation -Seconds $TimeoutSec

    do {
        $result = $Socket.ReceiveAsync($segment, $cts.Token).GetAwaiter().GetResult()
        if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
            throw "session fermee par le serveur : $($Socket.CloseStatusDescription)"
        }
        $null = $builder.Append([Text.Encoding]::UTF8.GetString($buffer, 0, $result.Count))
    } while (-not $result.EndOfMessage)

    return ($builder.ToString() | ConvertFrom-Json)
}

function Invoke-DerivRequest {
    <#
        Envoie une requete et rend la premiere reponse dont le msg_type
        correspond. Les messages intercalaires (ping du serveur, flux non
        sollicite) sont ignores plutot que confondus avec la reponse attendue.
    #>
    param($Socket, [hashtable]$Payload, [string]$Expect, [int]$TimeoutSec)

    Send-DerivRequest -Socket $Socket -Payload $Payload -TimeoutSec $TimeoutSec

    $limite = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $limite) {
        $reponse = Receive-DerivMessage -Socket $Socket -TimeoutSec $TimeoutSec

        if ($reponse.error) {
            throw "API Deriv [$($reponse.error.code)] : $($reponse.error.message)"
        }
        if ($reponse.msg_type -eq $Expect) {
            return $reponse
        }
        Write-Verbose "message ignore : $($reponse.msg_type)"
    }
    throw "aucune reponse de type '$Expect' recue en $TimeoutSec secondes"
}

function Close-DerivSocket {
    param($Socket)
    if (-not $Socket) { return }
    try {
        if ($Socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
            $cts = New-DerivCancellation -Seconds 5
            $null = $Socket.CloseAsync(
                [System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure,
                'fin', $cts.Token).GetAwaiter().GetResult()
        }
    }
    catch {
        Write-Verbose "fermeture non propre : $($_.Exception.Message)"
    }
    finally {
        $Socket.Dispose()
    }
}

# ------------------------------------------------------------------ etapes --

if ([string]::IsNullOrWhiteSpace($Token)) {
    throw @'
Aucun jeton fourni.

Definissez la variable d environnement puis relancez :

    $env:DERIV_API_TOKEN = 'votre-jeton'
    .\scripts\deriv\Connect-DerivApi.ps1

Le jeton se cree sur app.deriv.com > Parametres > Jetons API.
'@
}

$uri = "${Endpoint}?app_id=$AppId&l=FR"
$socket = $null

try {
    Write-Host "Connexion a $uri" -ForegroundColor Cyan
    $socket = Connect-DerivSocket -Uri $uri -TimeoutSec $TimeoutSec
    Write-Host '  [OK] canal WebSocket ouvert' -ForegroundColor Green

    # 1. authentification -----------------------------------------------------
    $auth = (Invoke-DerivRequest -Socket $socket -TimeoutSec $TimeoutSec `
        -Payload @{ authorize = $Token } -Expect 'authorize').authorize

    Write-Host ''
    Write-Host 'Compte' -ForegroundColor Cyan
    Write-Host "  identifiant : $($auth.loginid)"
    Write-Host "  type        : $(if ($auth.is_virtual -eq 1) { 'demo' } else { 'REEL' })"
    Write-Host "  devise      : $($auth.currency)"
    Write-Host "  solde       : $($auth.balance)"
    Write-Host "  pays        : $($auth.country)"
    Write-Host "  portee      : $($auth.scopes -join ', ')"

    if ($auth.account_list) {
        $liste = $auth.account_list | ForEach-Object {
            "$($_.loginid)($($_.currency))$(if ($_.is_virtual -eq 1) { ' demo' } else { '' })"
        }
        Write-Host "  comptes     : $($liste -join '  ')"
    }

    # Un jeton porteur de droits d ecriture n a rien a faire dans un script de
    # lecture : on le signale sans bloquer, la decision reste a l utilisateur.
    $sensibles = @($auth.scopes | Where-Object { $_ -in @('trade', 'trading_information', 'payments', 'admin') })
    if ($sensibles.Count -gt 0) {
        Write-Warning "Ce jeton porte des droits etendus ($($sensibles -join ', ')). Pour une simple consultation, un jeton limite a « read » suffit."
    }
    if ($auth.is_virtual -ne 1) {
        Write-Warning 'Ce jeton donne acces a un compte REEL.'
    }

    if ($NoTick) {
        Write-Host ''
        Write-Host 'Jeton valide.' -ForegroundColor Green
        return
    }

    # 2. etat du marche -------------------------------------------------------
    $symboles = (Invoke-DerivRequest -Socket $socket -TimeoutSec $TimeoutSec `
        -Payload @{ active_symbols = 'brief'; product_type = 'basic' } -Expect 'active_symbols').active_symbols

    $ouverts = @($symboles | Where-Object { $_.exchange_is_open -eq 1 })
    $synthetiques = @($ouverts | Where-Object { $_.market -eq 'synthetic_index' })

    Write-Host ''
    Write-Host 'Marche' -ForegroundColor Cyan
    Write-Host "  symboles disponibles  : $($symboles.Count)"
    Write-Host "  ouverts maintenant    : $($ouverts.Count)"
    Write-Host "  dont synthetiques     : $($synthetiques.Count)"

    if (-not ($symboles | Where-Object { $_.symbol -eq $Symbol })) {
        throw "symbole '$Symbol' inconnu de l API. Exemples valides : $((($synthetiques | Select-Object -First 5).symbol) -join ', ')"
    }

    # 3. cotations ------------------------------------------------------------
    $histoire = Invoke-DerivRequest -Socket $socket -TimeoutSec $TimeoutSec `
        -Payload @{ ticks_history = $Symbol; end = 'latest'; count = 5; style = 'ticks' } -Expect 'history'

    $nom = ($symboles | Where-Object { $_.symbol -eq $Symbol }).display_name

    Write-Host ''
    Write-Host "Dernieres cotations : $Symbol ($nom)" -ForegroundColor Cyan
    for ($i = 0; $i -lt $histoire.history.times.Count; $i++) {
        $horodatage = [DateTimeOffset]::FromUnixTimeSeconds($histoire.history.times[$i]).ToLocalTime()
        Write-Host ("  {0:yyyy-MM-dd HH:mm:ss}  {1}" -f $horodatage, $histoire.history.prices[$i])
    }

    $age = ([DateTimeOffset]::UtcNow - [DateTimeOffset]::FromUnixTimeSeconds($histoire.history.times[-1])).TotalSeconds
    Write-Host ''
    Write-Host ("Connexion operationnelle. Derniere cotation vieille de {0:N0} s." -f $age) -ForegroundColor Green
}
finally {
    Close-DerivSocket -Socket $socket
}

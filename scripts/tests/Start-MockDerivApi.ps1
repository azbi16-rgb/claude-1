#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Faux serveur API Deriv, sur la boucle locale, pour tester le client sans
    reseau ni compte reel.

.DESCRIPTION
    Reproduit le strict necessaire du protocole : handshake WebSocket, puis les
    reponses a « authorize », « active_symbols » et « ticks_history », erreurs
    comprises. Sert a verifier que Connect-DerivApi.ps1 negocie la session,
    decoupe les trames et interprete les reponses correctement.

    Concu pour tourner dans un Start-Job : le script boucle sur MaxSessions
    connexions puis rend la main.

.PARAMETER Port
    Port d ecoute sur 127.0.0.1.

.PARAMETER MaxSessions
    Nombre de connexions servies avant l arret.

.PARAMETER ValidToken
    Seul jeton accepte ; tout autre valeur declenche l erreur InvalidToken,
    comme le fait l API reelle.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [int]$Port,
    [int]$MaxSessions = 4,
    [string]$ValidToken = 'jeton-de-test'
)

$ErrorActionPreference = 'Stop'

# PowerShell convertit $null en chaine vide pour un parametre [string], ce que
# AcceptWebSocketAsync refuse. La reflexion permet de passer un vrai null,
# c est-a-dire « aucun sous-protocole », ce qu attend le client.
$accepter = [System.Net.HttpListenerContext].GetMethod(
    'AcceptWebSocketAsync', [type[]]@([string]))
$sansSousProtocole = New-Object object[] 1

function Send-MockJson {
    param($Socket, $Objet)
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Objet | ConvertTo-Json -Compress -Depth 8))
    $segment = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $bytes)
    $null = $Socket.SendAsync(
        $segment,
        [System.Net.WebSockets.WebSocketMessageType]::Text,
        $true,
        [Threading.CancellationToken]::None).GetAwaiter().GetResult()
}

function Receive-MockJson {
    param($Socket)
    $buffer = New-Object byte[] 4096
    $segment = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $buffer)
    $builder = New-Object Text.StringBuilder
    do {
        $result = $Socket.ReceiveAsync($segment, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
        if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $null }
        $null = $builder.Append([Text.Encoding]::UTF8.GetString($buffer, 0, $result.Count))
    } while (-not $result.EndOfMessage)
    return ($builder.ToString() | ConvertFrom-Json)
}

function Get-MockResponse {
    param($Requete, [string]$ValidToken)

    if ($Requete.PSObject.Properties.Name -contains 'authorize') {
        if ($Requete.authorize -ne $ValidToken) {
            return @{
                msg_type = 'authorize'
                error    = @{ code = 'InvalidToken'; message = 'Token invalide.' }
            }
        }
        return @{
            msg_type  = 'authorize'
            authorize = @{
                loginid      = 'VRTC1234567'
                is_virtual   = 1
                currency     = 'USD'
                balance      = 10000
                country      = 'fr'
                scopes       = @('read')
                account_list = @(
                    @{ loginid = 'VRTC1234567'; currency = 'USD'; is_virtual = 1 }
                )
            }
        }
    }

    if ($Requete.PSObject.Properties.Name -contains 'active_symbols') {
        return @{
            msg_type       = 'active_symbols'
            active_symbols = @(
                @{ symbol = 'R_75'; display_name = 'Volatility 75 Index'; market = 'synthetic_index'; exchange_is_open = 1 }
                @{ symbol = 'R_100'; display_name = 'Volatility 100 Index'; market = 'synthetic_index'; exchange_is_open = 1 }
                @{ symbol = 'frxEURUSD'; display_name = 'EUR/USD'; market = 'forex'; exchange_is_open = 0 }
            )
        }
    }

    if ($Requete.PSObject.Properties.Name -contains 'ticks_history') {
        $maintenant = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $nombre = if ($Requete.count) { [int]$Requete.count } else { 5 }
        $temps = @(); $prix = @()
        for ($i = $nombre - 1; $i -ge 0; $i--) {
            $temps += ($maintenant - (2 * $i))
            $prix += [math]::Round(1000 + ($i * 1.5), 4)
        }
        return @{ msg_type = 'history'; history = @{ times = $temps; prices = $prix } }
    }

    return @{
        msg_type = 'error'
        error    = @{ code = 'UnrecognisedRequest'; message = 'Requete inconnue.' }
    }
}

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Start()

try {
    for ($session = 0; $session -lt $MaxSessions; $session++) {
        $contexte = $listener.GetContextAsync().GetAwaiter().GetResult()

        if (-not $contexte.Request.IsWebSocketRequest) {
            $contexte.Response.StatusCode = 400
            $contexte.Response.Close()
            continue
        }

        $socket = $accepter.Invoke($contexte, $sansSousProtocole).GetAwaiter().GetResult().WebSocket
        try {
            while ($socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
                $requete = Receive-MockJson -Socket $socket
                if ($null -eq $requete) { break }
                Send-MockJson -Socket $socket -Objet (Get-MockResponse -Requete $requete -ValidToken $ValidToken)
            }
        }
        catch {
            # Le client ferme parfois brutalement apres une erreur attendue :
            # ce n est pas un echec du serveur.
            Write-Verbose "session interrompue : $($_.Exception.Message)"
        }
        finally {
            $socket.Dispose()
        }
    }
}
finally {
    $listener.Stop()
    $listener.Close()
}

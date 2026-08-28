<#
.SYNOPSIS
    Lit la sortie de "tailscale status --json" et retrouve une machine du tailnet.

.DESCRIPTION
    Isolee dans son propre fichier pour etre testable sans Tailscale installe :
    les tests lui fournissent un extrait de JSON enregistre a l avance.
    Voir scripts/tests/run-tests.ps1.

    Deux fonctions publiques :
        ConvertFrom-TailscaleStatus  JSON brut       -> etat + liste de machines
        Resolve-TailscalePeer        liste + un nom  -> la machine visee

    Trois details du format de Tailscale justifient ce code :

    1. "Peer" n est pas un tableau mais un dictionnaire indexe par cle publique
       de noeud. Il faut donc parcourir ses proprietes, pas ses elements.
    2. "DNSName" se termine toujours par un point : "pc-bureau.tail1a2b.ts.net."
    3. "TailscaleIPs" contient une IPv4 en 100.x (plage CGNAT) et une IPv6 en
       fd7a:. Seule l IPv4 sert aux commandes courantes, on ne retient qu elle.
#>

function ConvertTo-TailscaleMachine {
    <#
    .SYNOPSIS
        Reduit un noeud Tailscale brut aux cinq champs qui servent ici.
        Fonction interne : utilisez ConvertFrom-TailscaleStatus.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        $Noeud
    )

    $complet = ''
    if ($Noeud.DNSName) { $complet = ([string]$Noeud.DNSName) -replace '\.$', '' }

    $nom = [string]$Noeud.HostName
    if ([string]::IsNullOrWhiteSpace($nom) -and $complet) { $nom = ($complet -split '\.')[0] }
    if ([string]::IsNullOrWhiteSpace($nom)) { $nom = '(sans nom)' }

    $ip = $null
    foreach ($adresse in @($Noeud.TailscaleIPs)) {
        if ("$adresse" -match '^\d{1,3}(\.\d{1,3}){3}$') { $ip = "$adresse"; break }
    }

    $os = [string]$Noeud.OS
    if ([string]::IsNullOrWhiteSpace($os)) { $os = 'inconnu' }

    $enLigne = $false
    if ($null -ne $Noeud.Online) { $enLigne = [bool]$Noeud.Online }

    [pscustomobject]@{
        Nom        = $nom
        NomComplet = $complet
        IP         = $ip
        OS         = $os
        EnLigne    = $enLigne
    }
}

function ConvertFrom-TailscaleStatus {
    <#
    .SYNOPSIS
        Transforme la sortie de "tailscale status --json" en objet exploitable.

    .OUTPUTS
        Etat     : valeur brute de BackendState (Running, NeedsLogin, Stopped...)
        Connecte : vrai uniquement si Etat vaut Running
        Moi      : cette machine-ci
        Machines : les autres machines du tailnet, triees par nom
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Json
    )

    if ([string]::IsNullOrWhiteSpace($Json)) {
        throw "sortie vide : 'tailscale status --json' n a rien renvoye. Le service Tailscale est-il demarre ?"
    }

    try {
        $brut = $Json | ConvertFrom-Json
    }
    catch {
        throw "sortie illisible de 'tailscale status --json' : $($_.Exception.Message)"
    }

    $etat = [string]$brut.BackendState
    if ([string]::IsNullOrWhiteSpace($etat)) { $etat = 'Inconnu' }

    $moi = $null
    if ($brut.Self) { $moi = ConvertTo-TailscaleMachine -Noeud $brut.Self }

    $machines = @()
    if ($brut.Peer) {
        foreach ($propriete in $brut.Peer.PSObject.Properties) {
            $machines += ConvertTo-TailscaleMachine -Noeud $propriete.Value
        }
    }

    [pscustomobject]@{
        Etat     = $etat
        Connecte = ($etat -eq 'Running')
        Moi      = $moi
        Machines = @($machines | Sort-Object Nom)
    }
}

function Resolve-TailscalePeer {
    <#
    .SYNOPSIS
        Retrouve une machine du tailnet a partir d un nom, d un nom complet ou
        d une adresse IP.

    .DESCRIPTION
        Ordre de recherche, du plus precis au plus tolerant :
            1. adresse IP exacte             100.64.10.20
            2. nom court exact               pc-bureau
            3. nom complet exact             pc-bureau.tail1a2b.ts.net
            4. fragment de nom, s il ne designe qu une seule machine

        La comparaison ignore la casse et le point final du nom complet.
        Une correspondance ambigue leve une erreur listant les candidates
        plutot que d en choisir une au hasard : se tromper de machine cible
        est plus couteux que de redemander le nom exact.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Machines,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Nom
    )

    if ($null -eq $Machines -or $Machines.Count -eq 0) {
        throw "aucune autre machine dans ce tailnet : connectez l autre PC au MEME compte Tailscale, puis relancez."
    }

    $cible   = $Nom.Trim().TrimEnd('.')
    $connues = ($Machines | ForEach-Object { $_.Nom }) -join ', '

    $exact = @($Machines | Where-Object { $_.IP -eq $cible })
    if ($exact.Count -eq 1) { return $exact[0] }

    $exact = @($Machines | Where-Object { $_.Nom -eq $cible })
    if ($exact.Count -eq 1) { return $exact[0] }

    $exact = @($Machines | Where-Object { $_.NomComplet -eq $cible })
    if ($exact.Count -eq 1) { return $exact[0] }

    $partiel = @($Machines | Where-Object {
        $_.Nom -like "*$cible*" -or $_.NomComplet -like "*$cible*"
    })

    if ($partiel.Count -eq 1) { return $partiel[0] }

    if ($partiel.Count -gt 1) {
        $candidats = ($partiel | ForEach-Object { $_.Nom }) -join ', '
        throw "plusieurs machines correspondent a '$Nom' : $candidats. Donnez le nom complet ou l adresse IP."
    }

    throw "machine '$Nom' introuvable dans ce tailnet. Machines connues : $connues"
}

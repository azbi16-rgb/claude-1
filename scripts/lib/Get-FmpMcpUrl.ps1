<#
.SYNOPSIS
    Construit l'URL du serveur MCP officiel de Financial Modeling Prep.

.DESCRIPTION
    Isolee dans son propre fichier pour rester testable sans cle API et sans
    reseau. Voir scripts/tests/run-tests.ps1.

    Le serveur FMP n'accepte la cle QUE dans la chaine de requete. Un en-tete
    « apikey: ... » ou « Authorization: Bearer ... » se fait refuser des la
    poignee de main avec « Unauthorized: Authentication required ».
    L'URL porte donc le secret, ce qui a deux consequences :

      - la cle doit etre encodee (EscapeDataString), sinon un caractere
        special la tronque silencieusement ;
      - toute URL affichee ou journalisee doit passer par -Masked, sinon la
        cle finit dans un historique de console ou un fichier de log.

    Adresse de reference :
    https://site.financialmodelingprep.com/developer/docs/mcp-server
#>

$script:FmpMcpEndpoint = 'https://financialmodelingprep.com/mcp'

function Get-FmpMcpEndpoint {
    <#
    .SYNOPSIS
        Renvoie l'URL du serveur MCP FMP, sans cle.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $script:FmpMcpEndpoint
}

function Get-FmpMcpUrl {
    <#
    .SYNOPSIS
        Renvoie l'URL de connexion complete, cle comprise.

    .PARAMETER ApiKey
        Cle API FMP.

    .PARAMETER Masked
        Remplace la cle par des etoiles en ne laissant que les 4 derniers
        caracteres. A utiliser pour tout ce qui est affiche a l'ecran.

    .EXAMPLE
        Get-FmpMcpUrl -ApiKey $cle
        Get-FmpMcpUrl -ApiKey $cle -Masked
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$ApiKey,

        [switch]$Masked
    )

    if ([string]::IsNullOrWhiteSpace($ApiKey)) {
        throw 'Cle API FMP vide. Recuperez-la sur https://site.financialmodelingprep.com/developer/docs/dashboard'
    }

    $cle = $ApiKey.Trim()

    if ($Masked) {
        $visible = if ($cle.Length -gt 4) { $cle.Substring($cle.Length - 4) } else { $cle }
        $affichee = ('*' * 8) + $visible
    }
    else {
        $affichee = [uri]::EscapeDataString($cle)
    }

    '{0}?apikey={1}' -f $script:FmpMcpEndpoint, $affichee
}

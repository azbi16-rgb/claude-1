<#
.SYNOPSIS
    Choisit le modele local et la taille de contexte en fonction de la VRAM.

.DESCRIPTION
    Isolee dans son propre fichier pour etre testable sans rien installer.
    Voir scripts/tests/run-tests.ps1.

    Budget memoire a respecter :
        poids du modele + cache KV + ~500 Mo reserves par le systeme

    Qwen3-8B en Q4_K_M pese 5,2 Go et son cache KV atteint ~1,2 Go a 8192
    tokens, soit ~6,9 Go : au-dessus des 6 Go d'une RTX 2060. D'ou le palier
    a 5500 Mo qui conserve le modele 8B mais retombe a 4096 tokens.
#>

function Select-LocalModel {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        # VRAM disponible en megaoctets. 0 signifie « aucun GPU detecte ».
        [Parameter(Mandatory)]
        [ValidateRange(0, [int]::MaxValue)]
        [int]$VramMB
    )

    if ($VramMB -ge 7000) { $model = 'qwen3:8b'; $ctx = 8192; $raison = 'VRAM confortable' }
    elseif ($VramMB -ge 5500) { $model = 'qwen3:8b'; $ctx = 4096; $raison = 'modele 8B tenable, contexte reduit pour rester en VRAM' }
    elseif ($VramMB -ge 3500) { $model = 'qwen3:4b'; $ctx = 8192; $raison = 'VRAM limitee, modele 4B avec contexte large' }
    else { $model = 'qwen3:4b'; $ctx = 4096; $raison = 'pas de GPU exploitable, repli processeur' }

    [pscustomobject]@{
        Model   = $model
        Context = $ctx
        Reason  = $raison
    }
}

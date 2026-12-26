-- El texto "Interact" que se quedaba pegado en la pantalla.
--
-- El juego lo quita cuando el jugador deja de mirar el objeto, pero se lo pide al propio
-- objeto. Si este desaparece mientras se le mira (otro lo ha cogido, o deja de llegar por la
-- red), no queda nadie que lo quite, y ademas tapa los avisos siguientes.
local U = require("util")

local Interaccion = {}
Interaccion.REVISION_MS = 500

local huerfano -- true si en la revision anterior ya sobraba: da tiempo al juego a quitarlo
local quitados

function Interaccion.reiniciar() huerfano, quitados = false, 0 end
Interaccion.reiniciar()

-- mando y cuerpo: los del jugador de esta PC, ya comprobados.
function Interaccion.revisar(mando, cuerpo)
    local interfaz = mando:GetHUD()
    local sobra = U.valido(interfaz) and U.valido(interfaz.InteractWidget)
        and not U.existe(cuerpo.BP_JigHelperComp.CurrentTracActor)
    if sobra and huerfano then
        interfaz:RemoveInteractAndLootWidgets()
        quitados, sobra = quitados + 1, false
    end
    huerfano = sobra
end

function Interaccion.resumen()
    return string.format("interaccion: %d textos pegados quitados", quitados)
end

return Interaccion

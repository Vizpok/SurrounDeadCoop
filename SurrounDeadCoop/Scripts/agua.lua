-- Nadar en la PC del invitado.
--
-- El juego solo pone en marcha la deteccion del agua en la PC del anfitrion: el invitado
-- caminaba por el fondo y se ahogaba sin ver la barra de oxigeno. Aqui se mira con la misma
-- funcion del juego. No se arranca su detector: repite un aviso fiable cada 0,01 s mientras se
-- nada, y Unreal acabaria cortando la conexion.
local U = require("util")

local Agua = {}
Agua.REVISION_MS = 50

local NADA, BAJO_EL_AGUA = 0.65, 0.999 -- parte del cuerpo cubierta, como en el juego
local LECTURAS_PARA_SALIR = 4          -- para que no parpadee en la orilla
local HASTA_LA_SUPERFICIE = 30         -- cm: el juego no deja subir mas a quien nada
local NADANDO = 4                      -- EMovementMode::MOVE_Swimming

local estado, banos

function Agua.reiniciar() estado, banos = nil, 0 end
Agua.reiniciar()

local function poner(s, nada, bajo)
    if estado.nada ~= nada then
        estado.nada = nada
        s["IsSwimming?"], s["InWater?"] = nada, nada
        s["OnRep_IsSwimming?"](s)
        if nada then banos = banos + 1 end
    end
    if estado.bajo ~= bajo then
        estado.bajo = bajo
        s["UnderWater?"] = bajo
        s["OnRep_UnderWater?"](s)
    end
end

-- Sin este tope, al nadar mirando hacia arriba el invitado salia del agua, caia y volvia a nadar
-- una y otra vez. superficie: altura del agua. Devuelve si se ha quedado flotando.
local function flotar(cuerpo, superficie)
    local m, l, tope = cuerpo.CharacterMovement, cuerpo:K2_GetActorLocation(), superficie - HASTA_LA_SUPERFICIE
    if m.MovementMode ~= NADANDO or l.Z <= tope + 1 then return false end
    cuerpo:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = tope }, true, {}, false)
    if cuerpo:K2_GetActorLocation().Z > tope + 1 then return false end -- hay suelo: es la orilla
    local v = m.Velocity
    if v.Z > 0 then m.Velocity = { X = v.X, Y = v.Y, Z = 0 } end
    return true
end

function Agua.revisar(_, cuerpo)
    if U.modo(cuerpo) ~= "invitado" then return end
    local s, nombre = cuerpo.SwimmingComponent, cuerpo:GetFullName()
    if not estado or estado.nombre ~= nombre then
        estado = { nombre = nombre, nada = false, bajo = false, fuera = 0 }
    end
    if cuerpo["PlayerDead?"] == true then return poner(s, false, false) end
    if not U.valido(s.Player) then s.Player = cuerpo end
    local d, punto = {}, {}
    s:WaterTrace(d, punto)
    local escalera = cuerpo["ClimbingLadder?"] == true
    if estado.nada and not escalera and d.Deepness > 0 and flotar(cuerpo, punto.Z) then
        estado.fuera = 0
        return poner(s, true, false)
    end
    local nada = d.Deepness >= NADA and not escalera
    if nada or not estado.nada then
        estado.fuera = 0
    else
        estado.fuera = estado.fuera + 1
        if estado.fuera < LECTURAS_PARA_SALIR then return end
    end
    poner(s, nada, nada and d.Deepness >= BAJO_EL_AGUA)
end

function Agua.resumen() return string.format("agua: %d veces a nado (invitado)", banos) end

return Agua

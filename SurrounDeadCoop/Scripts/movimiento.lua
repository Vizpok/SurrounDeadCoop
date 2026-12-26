-- Que los companeros se muevan sin saltos en la pantalla del anfitrion.
--
-- El anfitrion calcula el paso de cada invitado con la velocidad que cree que lleva y luego
-- lo coloca donde dice el invitado, de golpe. Si las dos velocidades son iguales, el sitio
-- coincide y Unreal suaviza el resto. El juego manda la velocidad con mensajes que se pueden
-- perder; aqui cada invitado cuenta la suya, y el anfitrion la usa solo para ese personaje.
local U = require("util")
local Correo = require("correo")

local Movimiento = {}
Movimiento.REVISION_MS = 50

local VELOCIDAD_MAXIMA = 1500 -- el juego llega a 750; lo que pase de aqui no es creible
local SUAVIZADO_S = 0.1       -- Unreal trae 0,04: poco para jugar por internet

local dicho   -- invitado: lo ultimo que conto
local pedidas -- anfitrion: [nombre del mando] = { mando, andar, agachado }

function Movimiento.reiniciar() dicho, pedidas = nil, {} end
Movimiento.reiniciar()

-- Invitado
local function contar(mando, cuerpo)
    local m = cuerpo.CharacterMovement
    local texto = string.format("%.2f %.2f", m.MaxWalkSpeed, m.MaxWalkSpeedCrouched)
    local clave = cuerpo:GetFullName() .. texto
    if clave == dicho then return end
    Correo.pedir(mando, "velocidad", texto)
    dicho = clave
end

-- Anfitrion
local function creible(v) return v ~= nil and v > 0 and v <= VELOCIDAD_MAXIMA end

function Movimiento.engancharMensajes()
    Correo.atender("velocidad", function(mando, texto)
        local andar, agachado = texto:match("^([%d%.]+) ([%d%.]+)$")
        andar, agachado = tonumber(andar), tonumber(agachado)
        if not creible(andar) or not creible(agachado) then return end
        pedidas[mando:GetFullName()] = { mando = mando, andar = andar, agachado = agachado }
    end)
end

-- Solo el valor: la funcion del juego se lo reenviaria al invitado y le pisaria el suyo.
local function aplicar(esJugador)
    for nombre, p in pairs(pedidas) do
        if not U.existe(p.mando) then
            pedidas[nombre] = nil
        else
            local cuerpo = p.mando:K2_GetPawn()
            if esJugador(cuerpo) then
                local m = cuerpo.CharacterMovement
                if math.abs(m.MaxWalkSpeed - p.andar) > 0.5 then m.MaxWalkSpeed = p.andar end
                if math.abs(m.MaxWalkSpeedCrouched - p.agachado) > 0.5 then m.MaxWalkSpeedCrouched = p.agachado end
            end
        end
    end
end

function Movimiento.revisar(modo, mando, cuerpo, esJugador)
    if modo == "anfitrion" then aplicar(esJugador)
    elseif modo == "invitado" and mando and esJugador(cuerpo) then contar(mando, cuerpo) end
end

-- Antes de que se mueva por primera vez: Unreal copia estos tiempos al empezar.
function Movimiento.suavizar(cuerpo)
    U.intentar("suavizar movimiento", function()
        local m = cuerpo.CharacterMovement
        m.ListenServerNetworkSimulatedSmoothLocationTime = SUAVIZADO_S
        m.ListenServerNetworkSimulatedSmoothRotationTime = SUAVIZADO_S
    end)
end

-- El inventario y la pantalla de muerte ponen camara lenta. En la PC del anfitrion frena a
-- todos; en la de un invitado lo descuadra. Con el minimo y el maximo en 1 no puede cambiar.
function Movimiento.tiempoNormal(actor)
    U.intentar("tiempo normal", function()
        local mundo = actor:GetWorld().PersistentLevel.WorldSettings
        if mundo.MinGlobalTimeDilation ~= 1 or mundo.MaxGlobalTimeDilation ~= 1 then
            mundo.MinGlobalTimeDilation, mundo.MaxGlobalTimeDilation = 1, 1
        end
        if mundo.TimeDilation ~= 1 then mundo.TimeDilation = 1 end
    end)
end

function Movimiento.resumen()
    local lista = {}
    for _, p in pairs(pedidas) do lista[#lista + 1] = string.format("%.0f/%.0f", p.andar, p.agachado) end
    return "movimiento: velocidades recibidas " .. (#lista > 0 and table.concat(lista, ", ") or "ninguna")
end

return Movimiento
